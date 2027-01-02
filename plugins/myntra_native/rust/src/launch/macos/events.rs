//! What macOS says at the start, and the links it brings while the program runs.

use std::cell::RefCell;
use std::sync::atomic::Ordering;
use std::time::Duration;

use objc2::rc::Retained;
use objc2::runtime::{NSObject, NSObjectProtocol};
use objc2::{MainThreadMarker, MainThreadOnly, define_class, msg_send, sel};
use objc2_app_kit::{
    NSApplication, NSApplicationActivationPolicy, NSApplicationDidFinishLaunchingNotification,
};
use objc2_foundation::{
    NSAppleEventDescriptor, NSAppleEventManager, NSNotification, NSNotificationCenter,
};

use super::second::{self, First};
use crate::base::main_thread::{self, When};
use crate::base::{background, edition};
use crate::launch::{AT_LOGIN, came, links};

pub const fn code(letters: &[u8; 4]) -> u32 {
    u32::from_be_bytes(*letters)
}

pub const INTERNET_EVENT: u32 = code(b"GURL");
pub const GET_URL: u32 = code(b"GURL");
pub const CORE_EVENT: u32 = code(b"aevt");
pub const OPEN_APPLICATION: u32 = code(b"oapp");
pub const DIRECT_OBJECT: u32 = code(b"----");
const PROPERTIES: u32 = code(b"prdt");
const AS_LOGIN_ITEM: u32 = code(b"lgit");

const CHECK_LOOPBACK: &str = "--check-loopback";

/// A link that the program was started for comes on its own, right before or after the
/// start is over.
const LINKS_TO_COME: Duration = Duration::from_millis(250);

/// For the one that runs to take over. After that the lock on the data folder decides.
const PATIENCE: Duration = Duration::from_secs(10);

thread_local! {
    /// The one that was there before, which has the data folder. On the main thread.
    static BEFORE_US: RefCell<Option<First>> = const { RefCell::new(None) };
}

define_class!(
    // SAFETY: `NSObject` asks nothing of its subclasses, and this one is never dropped
    // by hand.
    #[unsafe(super(NSObject))]
    #[thread_kind = MainThreadOnly]
    #[name = "MyntraLaunchEvents"]
    struct Events;

    // SAFETY: nothing is overridden.
    unsafe impl NSObjectProtocol for Events {}

    impl Events {
        #[unsafe(method(openLink:reply:))]
        fn open_link(&self, event: &NSAppleEventDescriptor, _reply: &NSAppleEventDescriptor) {
            guarded(|| link_came(event));
        }

        #[unsafe(method(didLaunch:))]
        fn did_launch(&self, _notification: &NSNotification) {
            guarded(launched);
        }
    }
);

/// A panic may not go out into AppKit.
fn guarded(work: impl FnOnce()) {
    if std::panic::catch_unwind(std::panic::AssertUnwindSafe(work)).is_err() {
        log::error!("an event at the start panicked");
    }
}

/// Before the first event is handled, or the link that started the program is lost.
pub fn will_launch() {
    let Some(main_thread) = MainThreadMarker::new() else {
        log::error!("the start was told on another thread");
        return;
    };
    links().start_begins();
    let events = Events::alloc(main_thread).set_ivars(());
    // SAFETY: an object that is new gets the one call every object needs.
    let events: Retained<Events> = unsafe { msg_send![super(events), init] };
    // SAFETY: both selectors are methods of the object with the arguments that go with
    // them, and it is never freed.
    unsafe {
        let _: () = msg_send![
            &NSAppleEventManager::sharedAppleEventManager(),
            setEventHandler: &*events,
            andSelector: sel!(openLink:reply:),
            forEventClass: INTERNET_EVENT,
            andEventID: GET_URL
        ];
        NSNotificationCenter::defaultCenter().addObserver_selector_name_object(
            &events,
            sel!(didLaunch:),
            Some(NSApplicationDidFinishLaunchingNotification),
            None,
        );
    }
    std::mem::forget(events);

    let is_check = std::env::args_os().any(|argument| argument == CHECK_LOOPBACK);
    let first = (!is_check).then(second::running_before_us).flatten();
    if let Some(first) = first {
        NSApplication::sharedApplication(main_thread)
            .setActivationPolicy(NSApplicationActivationPolicy::Accessory);
        BEFORE_US.with(|before_us| before_us.replace(Some(first)));
    }
}

fn link_came(event: &NSAppleEventDescriptor) {
    let Some(link) = parameter(event, DIRECT_OBJECT).and_then(|link| link.stringValue()) else {
        return;
    };
    came(&[link.to_string()]);
}

fn parameter(
    event: &NSAppleEventDescriptor,
    keyword: u32,
) -> Option<Retained<NSAppleEventDescriptor>> {
    // SAFETY: the method takes one such code and returns a descriptor or nil.
    unsafe { msg_send![event, paramDescriptorForKeyword: keyword] }
}

/// The event that started the program is the current one while AppKit says it is over.
/// This is the first moment macOS tells a login from a click.
fn launched() {
    if let Some(first) = BEFORE_US.with(RefCell::take) {
        background::spawn(async move {
            tokio::time::sleep(LINKS_TO_COME).await;
            let _ = main_thread::post(When::Settled, move || {
                let waiting = links().waiting();
                first.take_over(waiting);
            });
            tokio::time::sleep(PATIENCE).await;
            links().start_is_over();
        });
        return;
    }
    let event = NSAppleEventManager::sharedAppleEventManager().currentAppleEvent();
    if event.is_some_and(|event| is_login(&event)) {
        started_at_login();
    }
    links().start_is_over();
}

fn started_at_login() {
    AT_LOGIN.store(true, Ordering::SeqCst);
    log::info!("started at login");
    // The interface says seconds later whether there is to be a window, and a window
    // that shows brings the icon along.
    if let Some(main_thread) = MainThreadMarker::new()
        && edition::chosen().is_ok()
    {
        NSApplication::sharedApplication(main_thread)
            .setActivationPolicy(NSApplicationActivationPolicy::Accessory);
    }
}

fn is_login(event: &NSAppleEventDescriptor) -> bool {
    // SAFETY: both methods take nothing and return a code of four letters.
    let (class, id): (u32, u32) =
        unsafe { (msg_send![event, eventClass], msg_send![event, eventID]) };
    (class, id) == (CORE_EVENT, OPEN_APPLICATION)
        && parameter(event, PROPERTIES).is_some_and(|properties| {
            // On its way the code loses that it was one of a list.
            [properties.enumCodeValue(), properties.typeCodeValue()].contains(&AS_LOGIN_ITEM)
        })
}

#[cfg(test)]
mod tests {
    use super::*;
    use objc2::class;

    fn event(class_of: u32, id: u32) -> Retained<NSAppleEventDescriptor> {
        let to = NSAppleEventDescriptor::currentProcessDescriptor();
        // SAFETY: the method with the arguments Foundation documents for it.
        unsafe {
            msg_send![
                class!(NSAppleEventDescriptor),
                appleEventWithEventClass: class_of,
                eventID: id,
                targetDescriptor: &*to,
                returnID: -1_i16,
                transactionID: 0_i32
            ]
        }
    }

    fn with(event: &NSAppleEventDescriptor, keyword: u32, value: &NSAppleEventDescriptor) {
        // SAFETY: as above.
        unsafe { msg_send![event, setParamDescriptor: value, forKeyword: keyword] }
    }

    #[test]
    fn only_the_login_is_taken_for_one() {
        let login = NSAppleEventDescriptor::descriptorWithEnumCode(AS_LOGIN_ITEM);
        let service = NSAppleEventDescriptor::descriptorWithEnumCode(code(b"svit"));
        let plain = event(CORE_EVENT, OPEN_APPLICATION);
        assert!(!is_login(&plain));
        with(&plain, PROPERTIES, &service);
        assert!(!is_login(&plain));
        with(&plain, PROPERTIES, &login);
        assert!(is_login(&plain));
        let login_as_a_type = NSAppleEventDescriptor::descriptorWithTypeCode(AS_LOGIN_ITEM);
        with(&plain, PROPERTIES, &login_as_a_type);
        assert!(is_login(&plain));
        let link = event(INTERNET_EVENT, GET_URL);
        with(&link, PROPERTIES, &login);
        assert!(!is_login(&link));
    }
}
