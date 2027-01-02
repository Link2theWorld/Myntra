//! Network services. Reading goes through the system's own interface, which takes less
//! than a millisecond. Writing that way asks for a password every time, so the tool of
//! the system writes, which does not ask an administrator.

use std::ffi::c_void;
use std::path::PathBuf;
use std::ptr::NonNull;
use std::sync::mpsc::channel;
use std::thread;
use std::time::Duration;

use block2::RcBlock;
use dispatch2::DispatchQueue;
use objc2_app_kit::{NSRunningApplication, NSWorkspace, NSWorkspaceOpenConfiguration};
use objc2_core_foundation::{
    CFArray, CFBoolean, CFDictionary, CFLocale, CFNumber, CFRetained, CFString, CFType,
    CFUserNotification, kCFUserNotificationAlertHeaderKey, kCFUserNotificationAlertMessageKey,
    kCFUserNotificationAlternateButtonTitleKey, kCFUserNotificationAlternateResponse,
    kCFUserNotificationCautionAlertLevel, kCFUserNotificationDefaultButtonTitleKey,
    kCFUserNotificationDefaultResponse,
};
use objc2_foundation::{NSArray, NSError, NSString, NSURL};
use objc2_system_configuration::{
    SCDynamicStore, SCDynamicStoreContext, SCNetworkService, SCNetworkSet, SCPreferences,
};
use serde_json::{Value, json};

use super::layout::Layout;
use super::layout::piece::{BYPASS, DISCOVERY, SCRIPT, SECURE, SOCKS, WEB};
use super::process::Process;
use super::system::{Change, Place, Settings, System};
use super::tool;
use super::words::{Answer, Words};
use crate::base::{Failure, FailureKind, bundle};
use crate::wiring::Farewell;

const TOOL: &str = "/usr/sbin/networksetup";
const NEEDS_ADMIN: i32 = 14;

/// What a proxy is called by the tool, and in the preferences.
const PROXIES: [(&str, &str, &str); 3] = [
    (WEB, "webproxy", "HTTP"),
    (SECURE, "securewebproxy", "HTTPS"),
    (SOCKS, "socksfirewallproxy", "SOCKS"),
];

#[derive(Default)]
pub struct Here;

impl System for Here {
    fn places(&mut self) -> Result<Vec<Place>, Failure> {
        let preferences = preferences()?;
        let location = location(&preferences)?;
        let order = strings(location.service_order());
        let in_use = service_in_use();
        let mut places = Vec::new();
        for service in services(&location) {
            let Some(id) = service.service_id().map(|id| id.to_string()) else {
                continue;
            };
            let is_in_use = in_use.as_ref() == Some(&id);
            // The tool does not know a hidden one, so it is only worth a word when the
            // computer is online over it.
            if !service.enabled() || (is_hidden(&preferences, &id) && !is_in_use) {
                continue;
            }
            let at = order.iter().position(|known| *known == id);
            let place = Place {
                name: name_of(&service),
                id,
                layout: Layout::Mac,
                is_unsure: false,
                is_copy: false,
            };
            places.push((!is_in_use, at.unwrap_or(usize::MAX), place));
        }
        places.sort_by_key(|(is_idle, at, _)| (*is_idle, *at));
        Ok(places.into_iter().map(|(_, _, place)| place).collect())
    }

    fn read(&mut self, place: &Place) -> Result<Option<Settings>, Failure> {
        let preferences = preferences()?;
        let service = format!("/NetworkServices/{}", place.id);
        if value_at(&preferences, &service).is_none() {
            return Ok(None);
        }
        service_here(&preferences, &place.id)?;
        let proxies = value_at(&preferences, &format!("{service}/Proxies"));
        Ok(Some(settings_in(&proxies.unwrap_or(Value::Null))))
    }

    fn write(&mut self, place: &Place, now: &Settings, then: &Settings) -> Result<(), Failure> {
        write(place, now, then)
    }

    fn write_all(&mut self, changes: &[Change]) -> Vec<Result<(), Failure>> {
        together(changes, |change| {
            write(&change.place, &change.now, &change.then)
        })
    }

    fn finish(&mut self) -> Result<(), Failure> {
        Ok(())
    }
}

fn write(place: &Place, now: &Settings, then: &Settings) -> Result<(), Failure> {
    let preferences = preferences()?;
    let service = service_here(&preferences, &place.id)?;
    let name = name_of(&service);
    let steps = steps(&name, now, then);
    run_all(&steps.first)?;
    let ends = together(&steps.together, |chain| run_all(chain));
    ends.into_iter().collect()
}

/// They wait for each other inside the system, and still it is faster than one after the
/// other. Each of them gets its turn, whatever becomes of the others.
fn together<T: Sync>(
    all: &[T],
    work: impl Fn(&T) -> Result<(), Failure> + Sync,
) -> Vec<Result<(), Failure>> {
    thread::scope(|scope| {
        let work = &work;
        let started: Vec<_> = all
            .iter()
            .map(|one| scope.spawn(move || work(one)))
            .collect();
        let lost = || Failure::closed("proxy.lost");
        started
            .into_iter()
            .map(|one| one.join().unwrap_or_else(|_| Err(lost())))
            .collect()
    })
}

type Arguments = Vec<String>;

/// The list goes first, or for a moment the proxy would get what it is not meant to.
#[derive(Debug, Default, PartialEq, Eq)]
struct Steps {
    first: Vec<Arguments>,
    together: Vec<Vec<Arguments>>,
}

fn steps(service: &str, now: &Settings, then: &Settings) -> Steps {
    let command = |flag: &str, rest: &[&str]| -> Arguments {
        [flag, service]
            .iter()
            .chain(rest)
            .map(|&word| word.to_owned())
            .collect()
    };
    let word = |value: &Value| value.as_str().unwrap_or_default().to_owned();
    let state = |value: &Value| if *value == json!(true) { "on" } else { "off" };
    let mut steps = Steps::default();
    for (name, value) in then {
        let before = now.get(name).unwrap_or(&Value::Null);
        if value == before {
            continue;
        }
        let proxy = PROXIES.iter().find(|(piece, ..)| piece == name);
        if let Some((_, tool, _)) = proxy {
            let mut chain = Vec::new();
            let is_moved = value["host"] != before["host"] || value["port"] != before["port"];
            if is_moved {
                let port = value["port"].as_u64().unwrap_or_default().to_string();
                chain.push(command(
                    &format!("-set{tool}"),
                    &[&word(&value["host"]), &port],
                ));
            }
            // Setting the address switches it on.
            if !is_moved || state(&value["on"]) == "off" {
                chain.push(command(&format!("-set{tool}state"), &[state(&value["on"])]));
            }
            steps.together.push(chain);
        } else if name == SCRIPT {
            let mut chain = Vec::new();
            let is_moved = value["url"] != before["url"];
            if is_moved {
                // An empty one is refused.
                let url = match word(&value["url"]) {
                    url if url.is_empty() => " ".to_owned(),
                    url => url,
                };
                chain.push(command("-setautoproxyurl", &[&url]));
            }
            if !is_moved || state(&value["on"]) == "off" {
                chain.push(command("-setautoproxystate", &[state(&value["on"])]));
            }
            steps.together.push(chain);
        } else if name == DISCOVERY {
            let discovery = command("-setproxyautodiscovery", &[state(value)]);
            steps.together.push(vec![discovery]);
        } else if name == BYPASS {
            let entries: Vec<&str> = value
                .as_array()
                .into_iter()
                .flatten()
                .filter_map(Value::as_str)
                .collect();
            let entries = if entries.is_empty() {
                vec!["Empty"]
            } else {
                entries
            };
            steps
                .first
                .push(command("-setproxybypassdomains", &entries));
        }
    }
    steps
}

fn run_all(commands: &[Arguments]) -> Result<(), Failure> {
    for arguments in commands {
        let ended = tool::run(TOOL, arguments)?;
        if ended.code != 0 {
            let kind = match ended.code {
                NEEDS_ADMIN => FailureKind::NeedsAdmin,
                _ => FailureKind::Other,
            };
            return Err(Failure::new(kind, "proxy.networksetup")
                .with_os_code(ended.code)
                .with_detail(ended.output.trim()));
        }
    }
    Ok(())
}

/// What was never set is as good as off and empty: the tool can only go back to that.
fn settings_in(proxies: &Value) -> Settings {
    let text = |key: &str| proxies[key].as_str().unwrap_or_default().trim().to_owned();
    let is_on = |key: &str| {
        let value = &proxies[key];
        value.as_i64().is_some_and(|number| number != 0) || value.as_bool() == Some(true)
    };
    let mut settings = Settings::new();
    for (name, _, key) in PROXIES {
        let proxy = json!({
            "on": is_on(&format!("{key}Enable")),
            "host": text(&format!("{key}Proxy")),
            "port": proxies[format!("{key}Port")].as_u64().unwrap_or_default(),
        });
        settings.insert(name.to_owned(), proxy);
    }
    let script = json!({
        "on": is_on("ProxyAutoConfigEnable"),
        "url": text("ProxyAutoConfigURLString"),
    });
    settings.insert(SCRIPT.to_owned(), script);
    settings.insert(
        DISCOVERY.to_owned(),
        json!(is_on("ProxyAutoDiscoveryEnable")),
    );
    let list = proxies["ExceptionsList"].as_array().cloned();
    settings.insert(BYPASS.to_owned(), json!(list.unwrap_or_default()));
    settings
}

fn preferences() -> Result<CFRetained<SCPreferences>, Failure> {
    SCPreferences::new(None, &CFString::from_static_str("Myntra"), None)
        .ok_or_else(|| Failure::new(FailureKind::Other, "proxy.preferences"))
}

fn location(preferences: &SCPreferences) -> Result<CFRetained<SCNetworkSet>, Failure> {
    SCNetworkSet::current(preferences)
        .ok_or_else(|| Failure::new(FailureKind::Other, "proxy.no-location"))
}

fn services(location: &SCNetworkSet) -> Vec<CFRetained<SCNetworkService>> {
    let services = location.services();
    // SAFETY: the function gives an array of services.
    let services = services
        .as_ref()
        .map(|services| unsafe { services.cast_unchecked::<SCNetworkService>() });
    services
        .map(|services| services.to_vec())
        .unwrap_or_default()
}

/// The tool only reaches the network location that is in use.
fn service_here(
    preferences: &SCPreferences,
    id: &str,
) -> Result<CFRetained<SCNetworkService>, Failure> {
    let location = location(preferences)?;
    services(&location)
        .into_iter()
        .find(|service| {
            service
                .service_id()
                .is_some_and(|known| known.to_string() == id)
        })
        .ok_or_else(|| Failure::new(FailureKind::NotReady, "proxy.other-location"))
}

fn name_of(service: &SCNetworkService) -> String {
    service
        .name()
        .map(|name| name.to_string())
        .unwrap_or_default()
}

fn is_hidden(preferences: &SCPreferences, id: &str) -> bool {
    value_at(preferences, &format!("/NetworkServices/{id}/Interface"))
        .is_some_and(|interface| interface["HiddenConfiguration"] == json!(true))
}

fn service_in_use() -> Option<String> {
    ["IPv4", "IPv6"].into_iter().find_map(|family| {
        let key = CFString::from_str(&format!("State:/Network/Global/{family}"));
        let state = plain(&*SCDynamicStore::value(None, &key)?);
        Some(state["PrimaryService"].as_str()?.to_owned())
    })
}

fn value_at(preferences: &SCPreferences, path: &str) -> Option<Value> {
    let value = preferences.path_get_value(&CFString::from_str(path))?;
    Some(plain(&value))
}

fn strings(array: Option<CFRetained<CFArray>>) -> Vec<String> {
    let Some(array) = array else {
        return Vec::new();
    };
    plain(&array)
        .as_array()
        .into_iter()
        .flatten()
        .filter_map(|value| value.as_str().map(str::to_owned))
        .collect()
}

/// A property list as plain values. What has no such form is null.
fn plain(value: &CFType) -> Value {
    if let Some(text) = value.downcast_ref::<CFString>() {
        json!(text.to_string())
    } else if let Some(flag) = value.downcast_ref::<CFBoolean>() {
        json!(flag.as_bool())
    } else if let Some(number) = value.downcast_ref::<CFNumber>() {
        json!(number.as_i64())
    } else if let Some(array) = value.downcast_ref::<CFArray>() {
        // SAFETY: everything in a property list is an object.
        let array = unsafe { array.cast_unchecked::<CFType>() };
        array.to_vec().iter().map(|value| plain(value)).collect()
    } else if let Some(dictionary) = value.downcast_ref::<CFDictionary>() {
        // SAFETY: the keys of a property list are strings, and the values objects.
        let dictionary = unsafe { dictionary.cast_unchecked::<CFString, CFType>() };
        let (keys, values) = dictionary.to_vecs();
        let pairs = keys.iter().zip(&values);
        pairs
            .map(|(key, value)| (key.to_string(), plain(value)))
            .collect()
    } else {
        Value::Null
    }
}

/// Says when services come and go or their proxies change, until it is dropped.
pub struct Changes {
    store: CFRetained<SCDynamicStore>,
}

// SAFETY: the store may be used from any thread, and its queue does its own locking.
unsafe impl Send for Changes {}

type Notify = Box<dyn Fn() + Send + Sync>;

impl Changes {
    pub fn listen(notify: impl Fn() + Send + Sync + 'static) -> Result<Self, Failure> {
        let failed = || Failure::new(FailureKind::Other, "proxy.listen");
        let notify: NonNull<Notify> =
            NonNull::from(Box::leak(Box::new(Box::new(notify) as Notify)));
        let mut context = SCDynamicStoreContext {
            version: 0,
            info: notify.as_ptr().cast(),
            retain: None,
            release: Some(release),
            copyDescription: None,
        };
        let name = CFString::from_static_str("Myntra");
        // SAFETY: `info` is a `Notify`, which is what the two functions take it for, and
        // the store copies the rest.
        let store = unsafe { SCDynamicStore::new(None, &name, Some(changed), &mut context) };
        let Some(store) = store else {
            // SAFETY: nobody else got to see it.
            drop(unsafe { Box::from_raw(notify.as_ptr()) });
            return Err(failed());
        };
        let patterns = [
            "Setup:/Network/Global/.*",
            "Setup:/Network/Service/[^/]+",
            "Setup:/Network/Service/[^/]+/Proxies",
        ]
        .map(CFString::from_static_str);
        let patterns = CFArray::from_retained_objects(&patterns);
        let queue = DispatchQueue::new("myntra.proxy", None);
        // SAFETY: both arrays hold strings, or are none at all.
        let is_listening = unsafe {
            store.set_notification_keys(None, Some(patterns.as_opaque()))
                && store.set_dispatch_queue(Some(&queue))
        };
        is_listening.then_some(Self { store }).ok_or_else(failed)
    }
}

impl Drop for Changes {
    fn drop(&mut self) {
        // SAFETY: none at all ends the notifications.
        unsafe { self.store.set_dispatch_queue(None) };
    }
}

unsafe extern "C-unwind" fn changed(
    _: NonNull<SCDynamicStore>,
    _: NonNull<CFArray>,
    info: *mut c_void,
) {
    // SAFETY: the store holds it until `release`.
    unsafe { (*info.cast::<Notify>())() };
}

unsafe extern "C-unwind" fn release(info: NonNull<c_void>) {
    // SAFETY: made from a box by `listen`, and the store releases it once.
    drop(unsafe { Box::from_raw(info.as_ptr().cast::<Notify>()) });
}

/// Nothing to do here: the system asks the program to quit, which leads out of Myntra the
/// usual way.
pub struct Ending;

impl Ending {
    pub fn listen(_: impl Fn(Farewell) + Send + Sync + 'static) -> Result<Self, Failure> {
        Ok(Self)
    }
}

pub fn is_session_over() -> bool {
    false
}

/// As from the Dock, where a Myntra that the user has opened meanwhile is the one. Right
/// after a program is killed the system may still think that it runs.
pub fn open_again(arguments: &[&str]) -> Result<Process, Failure> {
    let program =
        std::env::current_exe().map_err(|error| Failure::from_io("proxy.open", &error))?;
    let app = bundle::outermost_app(&program)
        .ok_or_else(|| Failure::new(FailureKind::Other, "proxy.open"))?;
    let mut failure = None;
    for _ in 0..20 {
        match open_app(&app, arguments) {
            Ok(pid) => {
                if let Some(process) = Process::running(pid) {
                    return Ok(process);
                }
            }
            Err(error) => failure = Some(error),
        }
        thread::sleep(Duration::from_millis(50));
    }
    Err(failure.unwrap_or_else(|| Failure::new(FailureKind::Other, "proxy.open")))
}

fn open_app(app: &PathBuf, arguments: &[&str]) -> Result<u32, Failure> {
    let url = NSURL::from_directory_path(app)
        .ok_or_else(|| Failure::new(FailureKind::Invalid, "proxy.open"))?;
    let how = NSWorkspaceOpenConfiguration::configuration();
    let arguments: Vec<_> = arguments
        .iter()
        .map(|argument| NSString::from_str(argument))
        .collect();
    how.setArguments(&NSArray::from_retained_slice(&arguments));
    how.setActivates(false);
    how.setAddsToRecentItems(false);
    let (answer, answered) = channel();
    let done = RcBlock::new(move |app: *mut NSRunningApplication, error: *mut NSError| {
        // SAFETY: each is null or an object that lives for as long as this runs.
        let (app, error) = unsafe { (app.as_ref(), error.as_ref()) };
        let _ = answer.send(match (app, error) {
            (Some(app), _) => Ok(app.processIdentifier() as u32),
            (None, error) => {
                let code = error.map_or(0, |error| error.code() as i32);
                Err(Failure::new(FailureKind::Other, "proxy.open").with_os_code(code))
            }
        });
    });
    NSWorkspace::sharedWorkspace().openApplicationAtURL_configuration_completionHandler(
        &url,
        &how,
        Some(&done),
    );
    answered
        .recv_timeout(Duration::from_secs(20))
        .unwrap_or_else(|_| Err(Failure::new(FailureKind::TimedOut, "proxy.open")))
}

/// A box of the system, for which no window of ours and no place in the Dock is needed.
pub fn ask(title: &str, words: &Words) -> Option<Answer> {
    // SAFETY: these are constants of the system.
    let keys = unsafe {
        [
            kCFUserNotificationAlertHeaderKey?,
            kCFUserNotificationAlertMessageKey?,
            kCFUserNotificationDefaultButtonTitleKey?,
            kCFUserNotificationAlternateButtonTitleKey?,
        ]
    };
    let texts = [title, words.text, words.again, words.online].map(CFString::from_str);
    let texts = [&*texts[0], &*texts[1], &*texts[2], &*texts[3]];
    let description = CFDictionary::from_slices(&keys, &texts);
    let mut error = 0;
    // SAFETY: the dictionary maps strings to strings, and the number outlives the call.
    let question = unsafe {
        CFUserNotification::new(
            None,
            0.0,
            kCFUserNotificationCautionAlertLevel,
            &mut error,
            Some(description.as_opaque()),
        )
    }?;
    withdraw_when_ended(Question(question.clone()));
    let mut answer = 0;
    // SAFETY: the number outlives the call.
    let error = unsafe { question.receive_response(0.0, &mut answer) };
    if error != 0 {
        None
    } else if answer & 3 == kCFUserNotificationDefaultResponse {
        Some(Answer::OpenAgain)
    } else if answer & 3 == kCFUserNotificationAlternateResponse {
        Some(Answer::GoOnline)
    } else {
        None
    }
}

struct Question(CFRetained<CFUserNotification>);

// SAFETY: it is made for one thread to wait for the answer and another to withdraw it.
unsafe impl Send for Question {}

/// The system leaves the box standing when this process is ended, with nobody behind
/// the buttons.
fn withdraw_when_ended(question: Question) {
    // SAFETY: all zeros is an empty set, and the set outlives the calls.
    let signals = unsafe {
        let mut signals: libc::sigset_t = std::mem::zeroed();
        libc::sigemptyset(&mut signals);
        libc::sigaddset(&mut signals, libc::SIGTERM);
        libc::pthread_sigmask(libc::SIG_BLOCK, &signals, std::ptr::null_mut());
        signals
    };
    thread::spawn(move || {
        let question = question;
        let mut signal = 0;
        // SAFETY: both outlive the call.
        unsafe { libc::sigwait(&signals, &mut signal) };
        question.0.cancel();
        // SAFETY: has no preconditions.
        unsafe { libc::_exit(0) };
    });
}

pub fn language() -> String {
    strings(CFLocale::preferred_languages())
        .into_iter()
        .next()
        .unwrap_or_default()
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::proxy::layout::tests::{of_the_user, untouched};

    fn words(chain: &[Arguments]) -> Vec<String> {
        chain.iter().map(|command| command.join("|")).collect()
    }

    #[test]
    fn the_list_goes_ahead_of_the_proxy() {
        let before = untouched(Layout::Mac);
        let list = ["localhost".to_owned(), "10.*".to_owned()];
        let ours = Layout::Mac.ours(&before, 7890, &list).settings;
        let steps = steps("My / Wi-Fi", &before, &ours);
        assert_eq!(
            words(&steps.first),
            ["-setproxybypassdomains|My / Wi-Fi|localhost|10.*"]
        );
        let together: Vec<_> = steps.together.iter().map(|chain| words(chain)).collect();
        assert_eq!(
            together,
            [
                ["-setsecurewebproxy|My / Wi-Fi|127.0.0.1|7890"],
                ["-setsocksfirewallproxy|My / Wi-Fi|127.0.0.1|7890"],
                ["-setwebproxy|My / Wi-Fi|127.0.0.1|7890"],
            ]
        );
    }

    #[test]
    fn going_back_switches_off_what_writing_an_address_switched_on() {
        let before = untouched(Layout::Mac);
        let ours = Layout::Mac.ours(&before, 7890, &[]).settings;
        let steps = steps("Wi-Fi", &ours, &before);
        assert_eq!(steps.together.len(), 3);
        for chain in &steps.together {
            assert_eq!(chain.len(), 2);
            assert!(chain[0].ends_with(&["".to_owned(), "0".to_owned()]));
            assert!(chain[1][0].ends_with("state"));
            assert_eq!(chain[1][2], "off");
        }
    }

    #[test]
    fn a_list_and_a_script_are_emptied_with_the_words_the_tool_has_for_it() {
        let [own, script, discovery] = of_the_user(Layout::Mac);
        let mut empty = untouched(Layout::Mac);
        empty.insert(BYPASS.to_owned(), json!([]));
        assert_eq!(
            words(&steps("s", &own, &empty).first),
            ["-setproxybypassdomains|s|Empty"]
        );
        let steps_back = steps("s", &script, &untouched(Layout::Mac));
        assert_eq!(
            words(&steps_back.together[0]),
            ["-setautoproxyurl|s| ", "-setautoproxystate|s|off"]
        );
        let steps_on = steps("s", &untouched(Layout::Mac), &discovery);
        assert_eq!(
            words(&steps_on.together[0]),
            ["-setproxyautodiscovery|s|on"]
        );
        assert_eq!(steps("s", &own, &own), Steps::default());
    }

    #[test]
    fn what_was_never_set_reads_as_off_and_empty() {
        let bare = settings_in(&json!({
            "ExceptionsList": ["*.local", "169.254/16"],
            "FTPPassive": 1,
        }));
        assert_eq!(bare, untouched(Layout::Mac));
        let emptied = settings_in(&json!({
            "ExceptionsList": ["*.local", "169.254/16"],
            "HTTPEnable": 0, "HTTPProxy": "", "HTTPPort": 0,
            "ProxyAutoConfigEnable": 0, "ProxyAutoConfigURLString": " ",
        }));
        assert_eq!(emptied, bare);
        // The tool never touches the name for a password, so there is nothing to put back.
        let named = settings_in(&json!({
            "HTTPEnable": 1, "HTTPProxy": "p.example", "HTTPPort": 8080, "HTTPUser": "joe",
        }));
        assert_eq!(
            named[WEB],
            json!({"on": true, "host": "p.example", "port": 8080})
        );
    }

    #[test]
    fn the_services_of_this_mac_can_be_read() {
        let mut system = Here;
        for place in system.places().unwrap() {
            let settings = system.read(&place).unwrap().unwrap();
            assert_eq!(
                settings.keys().collect::<Vec<_>>(),
                untouched(Layout::Mac).keys().collect::<Vec<_>>()
            );
        }
        let gone = Place {
            id: "no-such-service".to_owned(),
            name: String::new(),
            layout: Layout::Mac,
            is_unsure: false,
            is_copy: false,
        };
        assert_eq!(system.read(&gone), Ok(None));
    }
}
