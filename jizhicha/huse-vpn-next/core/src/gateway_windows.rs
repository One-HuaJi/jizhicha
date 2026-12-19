//! Windows gateway sockets select their own uplink. Never replace another
//! application's route to the gateway or change the system default route.

use crate::error::{HuseVpnError, Result};
use std::net::{Ipv4Addr, SocketAddr};
use std::os::windows::io::AsRawSocket;
use std::time::Duration;
use tokio::net::{TcpSocket, TcpStream};
use tokio::process::Command;
use tokio::time::timeout;
use windows_sys::Win32::Networking::WinSock::{
    setsockopt, IPPROTO_IP, IP_UNICAST_IF, SOCKET_ERROR,
};

// Find-NetRoute performs a local routing-table lookup, without sending packets.
// Ask Windows for the preferred source on each eligible NIC; the unconstrained
// default can be the FlClash TUN even when a physical default is also present.
const SELECT_UPLINK: &str = r#"
$ErrorActionPreference = 'Stop'
$routes = Get-NetRoute -AddressFamily IPv4 -DestinationPrefix '0.0.0.0/0' -PolicyStore ActiveStore -ErrorAction SilentlyContinue
foreach ($route in $routes) {
    if ($route.State -eq 'Dead') { continue }
    $index = $route.InterfaceIndex
    $adapter = Get-NetAdapter -IncludeHidden -InterfaceIndex $index -ErrorAction SilentlyContinue
    if (!$adapter -or $adapter.Status -ne 'Up' -or !$adapter.HardwareInterface -or $adapter.Virtual) { continue }
    $source = Find-NetRoute -RemoteIPAddress $env:JIZHICHA_ROUTE_DESTINATION -InterfaceIndex $index -ErrorAction SilentlyContinue |
        Where-Object { $_.IPAddress -and $_.AddressState -eq 'Preferred' -and !$_.SkipAsSource } |
        Select-Object -First 1
    if ($source) {
        '{0}|{1}|{2}|{3}' -f $index,$source.IPAddress,[int]$route.RouteMetric,[int]$route.InterfaceMetric
    }
}
"#;

#[derive(Clone, Copy, PartialEq, Eq)]
pub struct GatewayInterface {
    index: u32,
    source: Ipv4Addr,
}

impl GatewayInterface {
    pub async fn select(gateway: Ipv4Addr) -> Result<Self> {
        let output = timeout(
            Duration::from_secs(12),
            Command::new("powershell.exe")
                .creation_flags(0x08000000) // CREATE_NO_WINDOW
                .kill_on_drop(true)
                .env("JIZHICHA_ROUTE_DESTINATION", gateway.to_string())
                .args(["-NoProfile", "-NonInteractive", "-Command", SELECT_UPLINK])
                .output(),
        )
        .await
        .map_err(|_| HuseVpnError::Tunnel("physical Gateway route lookup timed out".into()))?
        .map_err(|_| HuseVpnError::Tunnel("failed to inspect physical Gateway route".into()))?;
        if !output.status.success() {
            return Err(HuseVpnError::Tunnel(
                "failed to inspect physical Gateway route".into(),
            ));
        }
        Self::from_candidates(&String::from_utf8_lossy(&output.stdout)).ok_or_else(|| {
            HuseVpnError::Tunnel(
                "no physical IPv4 default route is available for the Gateway".into(),
            )
        })
    }

    fn from_candidates(rows: &str) -> Option<Self> {
        rows.lines()
            .filter_map(|line| {
                let mut fields = line.trim().split('|');
                let index = fields.next()?.parse::<u32>().ok()?;
                let source = fields.next()?.parse::<Ipv4Addr>().ok()?;
                let route_metric = fields.next()?.parse::<u32>().ok()?;
                let nic_metric = fields.next()?.parse::<u32>().ok()?;
                if fields.next().is_some()
                    || index == 0
                    || source.is_unspecified()
                    || source.is_loopback()
                    || source.is_link_local()
                    || source.is_multicast()
                    || source.is_broadcast()
                    || matches!(source.octets(), [198, 18 | 19, _, _])
                {
                    return None;
                }
                Some((
                    u64::from(route_metric) + u64::from(nic_metric),
                    Self { index, source },
                ))
            })
            .min_by_key(|(cost, nic)| (*cost, nic.index))
            .map(|(_, nic)| nic)
    }

    fn bound_socket(self) -> Result<TcpSocket> {
        let socket = TcpSocket::new_v4()?;
        // Winsock expects IP_UNICAST_IF as a DWORD in network byte order.
        // SAFETY: socket owns a live SOCKET; the four bytes stay alive for this call.
        let index = self.index.to_be_bytes();
        let rc = unsafe {
            setsockopt(
                socket.as_raw_socket() as _,
                IPPROTO_IP,
                IP_UNICAST_IF,
                index.as_ptr(),
                index.len() as i32,
            )
        };
        if rc == SOCKET_ERROR {
            return Err(HuseVpnError::Tunnel(
                "failed to bind Gateway socket to physical interface".into(),
            ));
        }
        socket
            .bind(SocketAddr::from((self.source, 0)))
            .map_err(|_| {
                HuseVpnError::Tunnel("failed to bind Gateway socket to physical address".into())
            })?;
        Ok(socket)
    }

    pub(crate) async fn connect(self, address: SocketAddr) -> Result<TcpStream> {
        // Never fall back to an unbound socket if the NIC disappeared mid-session.
        let socket = self.bound_socket()?;
        timeout(Duration::from_secs(10), socket.connect(address))
            .await
            .map_err(|_| HuseVpnError::Tunnel("Gateway TCP connection timed out".into()))?
            .map_err(|e| HuseVpnError::Tls(format!("TCP {e}")))
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn chooses_lowest_combined_metric_and_rejects_virtual_or_stale_sources() {
        let rows = "28|198.18.0.1|0|0\r\n29|198.19.2.1|0|1\r\n0|192.0.2.1|0|0\r\n\
                    12|169.254.1.2|1|1\r\ninvalid\r\n9|192.0.2.2|1|80\r\n\
                    4|192.0.2.3|10|25\r\n";
        let nic = GatewayInterface::from_candidates(rows).unwrap();
        assert_eq!(nic.index, 4);
        assert_eq!(nic.source, Ipv4Addr::new(192, 0, 2, 3));
        for rows in ["", "8|198.18.1.1|0|0", "3|127.0.0.1|0|0", "0|0.0.0.0|0|0"] {
            assert!(GatewayInterface::from_candidates(rows).is_none());
        }
    }

    #[tokio::test]
    async fn bound_connection_works_on_loopback() {
        // Windows reserves interface 1 for loopback. No external network involved.
        let nic = GatewayInterface {
            index: 1,
            source: Ipv4Addr::LOCALHOST,
        };
        let listener = tokio::net::TcpListener::bind((Ipv4Addr::LOCALHOST, 0))
            .await
            .unwrap();
        let client = nic.connect(listener.local_addr().unwrap()).await.unwrap();
        let (_, peer) = listener.accept().await.unwrap();
        assert_eq!(client.local_addr().unwrap(), peer);
        assert_eq!(peer.ip(), Ipv4Addr::LOCALHOST);
    }

    #[tokio::test]
    #[ignore = "requires an active physical IPv4 adapter, no external connection"]
    async fn local_uplink_is_bindable() {
        // TEST-NET address is used exclusively for a local route lookup.
        let nic = GatewayInterface::select(Ipv4Addr::new(192, 0, 2, 1))
            .await
            .unwrap();
        let socket = nic.bound_socket().unwrap();
        assert!(socket.local_addr().unwrap().ip() == nic.source);
    }
}
