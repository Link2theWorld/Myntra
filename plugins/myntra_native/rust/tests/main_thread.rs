//! Without the usual harness, which would keep the main thread for itself. Opens no
//! window and touches nothing outside this process.

#![allow(clippy::unwrap_used)]

#[path = "support/event_loop.rs"]
mod event_loop;

use std::sync::atomic::{AtomicUsize, Ordering};
use std::sync::{Arc, Mutex};
use std::time::Duration;

use myntra_native::base::background::{block_on, spawn};
use myntra_native::base::main_thread::{When, call, claim, is_main, post};
use myntra_native::base::{Failure, FailureKind};

fn main() {
    assert_eq!(
        post(When::Settled, || ()).unwrap_err().kind,
        FailureKind::NotReady
    );
    claim().unwrap();
    claim().unwrap();
    assert!(is_main());

    let checks = spawn(async {
        assert!(!is_main());
        comes_back_from_the_main_thread().await;
        keeps_the_order_and_never_runs_inside_another().await;
        survives_a_panic().await;
        refuses_a_second_main_thread();
    });
    let passed = Arc::new(Mutex::new(None));
    let into = passed.clone();
    spawn(async move {
        let result = tokio::time::timeout(Duration::from_secs(30), checks).await;
        *into.lock().unwrap() = Some(matches!(result, Ok(Ok(()))));
        post(When::Promptly, event_loop::stop).unwrap();
    });
    event_loop::run();
    let passed = *passed.lock().unwrap();
    assert_eq!(passed, Some(true));
    assert_eq!(block_on(async { 1 }), 1);
    println!("main thread: ok");
}

async fn comes_back_from_the_main_thread() {
    for when in [When::Settled, When::Promptly] {
        assert_eq!(call(when, || Ok(is_main())).await, Ok(true));
    }
    let failed = call::<()>(When::Settled, || Err(Failure::unsupported("test.no"))).await;
    assert_eq!(failed.unwrap_err().code, "test.no");
}

async fn keeps_the_order_and_never_runs_inside_another() {
    let inside = Arc::new(AtomicUsize::new(0));
    let order = Arc::new(Mutex::new(Vec::new()));
    for index in 0..200 {
        let (inside, order) = (inside.clone(), order.clone());
        post(When::Settled, move || {
            assert_eq!(inside.fetch_add(1, Ordering::SeqCst), 0);
            let (nested, later) = (inside.clone(), order.clone());
            post(When::Settled, move || {
                assert_eq!(nested.load(Ordering::SeqCst), 0);
                later.lock().unwrap().push(1000 + index);
            })
            .unwrap();
            order.lock().unwrap().push(index);
            inside.fetch_sub(1, Ordering::SeqCst);
        })
        .unwrap();
    }
    while order.lock().unwrap().len() < 400 {
        tokio::time::sleep(Duration::from_millis(1)).await;
    }
    let order = order.lock().unwrap();
    let first: Vec<_> = order
        .iter()
        .copied()
        .filter(|&index| index < 1000)
        .collect();
    let second: Vec<_> = order
        .iter()
        .copied()
        .filter(|&index| index >= 1000)
        .collect();
    assert!(first.is_sorted() && second.is_sorted());
}

async fn survives_a_panic() {
    let gone = call::<()>(When::Settled, || panic!("meant to happen")).await;
    assert_eq!(gone.unwrap_err().kind, FailureKind::Closed);
    assert_eq!(call(When::Settled, || Ok(5)).await, Ok(5));
}

fn refuses_a_second_main_thread() {
    assert_eq!(claim().unwrap_err().code, "main.second-thread");
}
