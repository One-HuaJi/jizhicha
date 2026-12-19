use std::fmt;
use thiserror::Error;

pub type Result<T> = std::result::Result<T, HuseVpnError>;

#[derive(Error)]
pub enum HuseVpnError {
    #[error("TLS error: {0}")]
    Tls(String),
    #[error("school accelerator authentication failed: {0}")]
    Authentication(String),
    #[error("NC protocol error: {0}")]
    Protocol(String),
    #[error("tunnel error: {0}")]
    Tunnel(String),
    #[error("network I/O error: {0}")]
    Io(#[from] std::io::Error),
}

impl fmt::Debug for HuseVpnError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str(&diagnostic_error(self))
    }
}

/// FFI status and debug output must never contain arbitrary OS, gateway or
/// driver text. Keep stable reasons recognized by the Dart client, plus the
/// strictly parsed numeric result codes needed to diagnose a rejected session.
pub fn diagnostic_error(error: impl fmt::Display) -> String {
    let raw = error.to_string();
    for (prefix, end) in [
        ("SAC LOGIN rejected (0x", ")"),
        (
            "SAC gateway rejected authentication-source enumeration (0x",
            ")",
        ),
        (
            "Gateway GET_USERDATA rejected session setup with status 0x",
            "",
        ),
    ] {
        if let Some((_, tail)) = raw.split_once(prefix) {
            if let Some(code) = tail.get(..8).and_then(|s| u32::from_str_radix(s, 16).ok()) {
                return format!("{prefix}{code:08x}{end}");
            }
        }
    }
    let lower = raw.to_ascii_lowercase();
    for reason in [
        "SAC LOGIN rejected",
        "no physical IPv4 default route",
        "failed to bind Gateway socket to physical interface",
        "failed to bind Gateway socket to physical address",
        "failed to inspect physical Gateway route",
        "physical Gateway route lookup timed out",
        "WintunStartSession failed",
        "failed to create Wintun adapter",
        "找不到 wintun.dll",
        "Gateway certificate SPKI pin mismatch",
        "Gateway heartbeat timed out",
        "Gateway session setup timed out",
        "Gateway authentication timed out",
        "Gateway TLS handshake timed out",
        "NC auth request timed out",
        "NC auth reply timed out",
        "Gateway returned an invalid virtual IPv4 address",
        "隧道已停止",
    ] {
        if lower.contains(&reason.to_ascii_lowercase()) {
            return reason.into();
        }
    }
    if lower.contains("certificate")
        || lower.contains("spki")
        || lower.starts_with("tls error: cert ")
    {
        return "Gateway certificate verification failed".into();
    }
    if lower.contains("timed out") || lower.contains("timeout") || lower.contains("超时") {
        return "Gateway operation timed out".into();
    }
    match raw.split_once(':').map(|(kind, _)| kind) {
        Some("TLS error") => "TLS error",
        Some("network I/O error") => "network I/O error",
        Some("NC protocol error") => "NC protocol error",
        Some("tunnel error") => "tunnel error",
        Some("school accelerator authentication failed") => "Gateway authentication failed",
        _ => "Native operation failed",
    }
    .into()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn diagnostics_never_echo_untrusted_details() {
        let detail = "demo-user demo-secret 192.0.2.9 C:\\private\\demo";
        for error in [
            HuseVpnError::Authentication(detail.into()),
            HuseVpnError::Tls(format!("Gateway certificate SPKI pin mismatch ({detail})")),
            HuseVpnError::Tunnel(format!("failed to create Wintun adapter: {detail}")),
            HuseVpnError::Protocol(detail.into()),
            HuseVpnError::Io(std::io::Error::other(detail)),
        ] {
            for value in [diagnostic_error(&error), format!("{error:?}")] {
                for private in detail.split_whitespace() {
                    assert!(!value.contains(private));
                }
            }
        }
    }

    #[test]
    fn diagnostic_reasons_keep_only_known_codes_and_categories() {
        for reason in [
            "SAC LOGIN rejected (0x020004ab)",
            "Gateway GET_USERDATA rejected session setup with status 0x00000001",
            "failed to bind Gateway socket to physical address",
            "failed to bind Gateway socket to physical interface",
            "Gateway TLS handshake timed out",
            "Gateway certificate SPKI pin mismatch",
        ] {
            assert_eq!(diagnostic_error(format!("{reason}: demo-secret")), reason);
        }
        assert_eq!(
            diagnostic_error("SAC LOGIN rejected (0xdemo-secret)"),
            "SAC LOGIN rejected"
        );
    }
}
