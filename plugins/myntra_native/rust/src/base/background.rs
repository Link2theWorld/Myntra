use std::future::Future;
use std::sync::LazyLock;

use flutter_rust_bridge::BaseAsyncRuntime;
use flutter_rust_bridge::for_generated::{
    NoOpErrorListener, SimpleExecutor, SimpleHandler, SimpleThreadPool,
};
use tokio::runtime::{Builder, Runtime};
use tokio::task::JoinHandle;

use super::Failure;

/// Two threads carry the sockets, the bus and every call the interface waits for,
/// so nothing on them may block. What blocks goes through [`blocking`], where at
/// most this many run at once and idle threads go away by themselves.
const MAX_BLOCKING: usize = 8;

static RUNTIME: LazyLock<Runtime> = LazyLock::new(|| {
    Builder::new_multi_thread()
        .worker_threads(2)
        .max_blocking_threads(MAX_BLOCKING)
        .thread_name("myntra-native")
        .enable_all()
        .build()
        .expect("a process that cannot start two threads cannot run at all")
});

pub fn spawn<F>(future: F) -> JoinHandle<F::Output>
where
    F: Future + Send + 'static,
    F::Output: Send + 'static,
{
    RUNTIME.spawn(future)
}

/// For a thread of our own that has nothing else to do. Never the main thread.
pub fn block_on<F: Future>(future: F) -> F::Output {
    RUNTIME.block_on(future)
}

pub async fn blocking<T, F>(work: F) -> Result<T, Failure>
where
    T: Send + 'static,
    F: FnOnce() -> Result<T, Failure> + Send + 'static,
{
    match RUNTIME.spawn_blocking(work).await {
        Ok(result) => result,
        Err(error) => Err(Failure::closed("background.failed").with_detail(error)),
    }
}

/// Has the bridge run its calls on the same two threads. Calls that are neither
/// `async` nor `sync` have nowhere to run, and the bridge was built without them.
#[derive(Debug, Default)]
pub struct Shared;

impl BaseAsyncRuntime for Shared {
    fn spawn<F>(&self, future: F) -> JoinHandle<F::Output>
    where
        F: Future + Send + 'static,
        F::Output: Send + 'static,
    {
        spawn(future)
    }
}

pub type Handler =
    SimpleHandler<SimpleExecutor<NoOpErrorListener, SimpleThreadPool, Shared>, NoOpErrorListener>;

pub fn handler() -> Handler {
    SimpleHandler::new(
        SimpleExecutor::new(NoOpErrorListener, SimpleThreadPool, Shared),
        NoOpErrorListener,
    )
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::base::FailureKind;

    #[test]
    fn a_panic_in_the_background_comes_back_as_a_failure() {
        let failed = block_on(blocking::<(), _>(|| panic!("no luck"))).unwrap_err();
        assert_eq!(failed.kind, FailureKind::Closed);
        assert_eq!(failed.code, "background.failed");
        assert_eq!(block_on(blocking(|| Ok(7))), Ok(7));
    }
}
