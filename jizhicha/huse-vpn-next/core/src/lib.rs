//! Verified protocol core for the HUSE Gateway/SecWorld VPN replacement.

pub mod error;
#[cfg(windows)]
pub mod gateway_windows;
pub mod nc;
pub mod sac;
pub mod tls;

#[cfg(windows)]
pub mod tunnel;

#[cfg(target_os = "android")]
pub mod tunnel_android;

/// Descriptor flags for OS handles passed in from the platform layer. Only
/// Unix targets have `fcntl`; Android is the only caller, but keeping the
/// helper compiled on every Unix target lets CI test it on Linux.
#[cfg(unix)]
pub mod tun_fd;

pub use error::{HuseVpnError, Result};

/// Only fixed messages, numeric counters and sanitized error codes belong here.
/// Native stderr can be captured by a parent console or Android logcat.
#[macro_export]
macro_rules! vpn_debug {
    ($($arg:tt)*) => {{
        if cfg!(debug_assertions) {
            eprintln!($($arg)*);
        }
    }};
}

/// Extra packet counters require an explicit opt-in even in debug builds.
pub(crate) fn packet_trace_enabled() -> bool {
    cfg!(debug_assertions) && std::env::var("HUSE_VPN_PACKET_TRACE").as_deref() == Ok("1")
}
