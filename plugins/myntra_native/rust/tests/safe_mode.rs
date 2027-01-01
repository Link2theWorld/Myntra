//! In safe mode the system proxy, the hotkeys, the start at login and the schemes
//! are left as they are, and the answers say so. The blocks are not even asked.

#![allow(clippy::unwrap_used)]

use myntra_native::api::common::{Runs, start};
use myntra_native::api::launch::{
    AutostartWish, autostart_read, autostart_reconcile, autostart_write, schemes_register,
};
use myntra_native::api::proxy::{
    ProxyHold, ProxyOutcome, ProxyWish, proxy_clear_leftovers, proxy_inspect, proxy_restore,
    proxy_take_over,
};
use myntra_native::api::shortcuts::{Shortcut, ShortcutProblem, shortcuts_apply};
use myntra_native::base::background::block_on;

#[test]
fn nothing_of_the_system_is_changed() {
    let identity = start("stage".to_owned(), true).unwrap();
    assert!(!identity.display_name.is_empty());
    assert!(start("concord".to_owned(), true).is_err());

    block_on(async {
        let wish = ProxyWish {
            port: 7890,
            bypass: Vec::new(),
        };
        for report in [
            proxy_take_over(wish).await,
            proxy_restore().await,
            proxy_clear_leftovers(7890).await,
        ] {
            assert_eq!(report.unwrap().outcome, ProxyOutcome::NothingToDo);
        }
        assert_eq!(proxy_inspect().await, Ok(ProxyHold::NotHeld));

        let wish = AutostartWish {
            enabled: true,
            version: "1.0.0".to_owned(),
            last_written_version: None,
        };
        let now = autostart_read().await;
        assert_eq!(autostart_write(true).await, now);
        assert_eq!(autostart_reconcile(wish).await, now);
        assert_eq!(schemes_register().await, Ok(Vec::new()));

        let results = shortcuts_apply(vec![Shortcut {
            id: "window".to_owned(),
            usb_key: 0x0007_0010,
            modifiers: Vec::new(),
            description: String::new(),
            runs: Runs::ToggleWindow,
        }])
        .await
        .unwrap();
        assert_eq!(results.len(), 1);
        assert_eq!(results[0].id, "window");
        assert_eq!(
            results[0].problem,
            Some(ShortcutProblem::DesktopUnsupported)
        );
    });
}
