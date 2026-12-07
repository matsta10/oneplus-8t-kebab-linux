//! SIGINT/SIGTERM handling so the VT is always returned to text mode.

use std::sync::atomic::{AtomicBool, AtomicI32, Ordering};

pub static STOP: AtomicBool = AtomicBool::new(false);
/// Set while the VT is released (another VT is in front).
pub static VT_PAUSED: AtomicBool = AtomicBool::new(false);
/// Requested redraw after a VT acquire.
pub static VT_DIRTY: AtomicBool = AtomicBool::new(false);
/// The console fd used by the VT release/acquire handlers.
pub static TTY_FD: AtomicI32 = AtomicI32::new(-1);

pub fn install() {
    unsafe {
        let h = handler as libc::sighandler_t;
        libc::signal(libc::SIGINT, h);
        libc::signal(libc::SIGTERM, h);
    }
}

extern "C" fn handler(_: libc::c_int) {
    STOP.store(true, Ordering::Relaxed);
}
