use std::cell::Cell;

use block2::RcBlock;
use objc2_core_foundation::{CFRunLoop, kCFRunLoopCommonModes, kCFRunLoopDefaultMode};

use super::{When, Work};
use crate::base::Failure;

pub(super) fn prepare() -> Result<(), Failure> {
    Ok(())
}

pub(super) fn post(when: When, work: Work) -> Result<(), Failure> {
    let main = CFRunLoop::main().ok_or_else(|| Failure::closed("main.gone"))?;
    // SAFETY: both are constants that Core Foundation sets before any code runs.
    let mode = unsafe {
        match when {
            When::Settled => kCFRunLoopDefaultMode,
            When::Promptly => kCFRunLoopCommonModes,
        }
    };
    let work = Cell::new(Some(work));
    let block = RcBlock::new(move || {
        if let Some(work) = work.take() {
            super::guarded(work);
        }
    });
    // SAFETY: the mode is a string, and the run loop keeps its own copy of the block,
    // which it runs once, on its own thread. The work it holds may go to any thread.
    unsafe { main.perform_block(mode.map(|mode| &**mode), Some(&block)) };
    main.wake_up();
    Ok(())
}
