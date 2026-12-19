# HUSE VPN Next

Clean-room replacement client for the HUSE Gateway/SecWorld SSL VPN.

The old project is treated only as a protocol evidence archive. This project
contains no local account registration, no official-client FFI, no web-proxy
success shortcut, and no hard-coded credentials.

The credential path is the native SAC exchange used by `gwsession.dll`, not
the HTML login page. Each SAC request uses a fresh Gateway-compatible TLS
connection; the login response yields the NC ticket directly. The Gateway
certificate is authenticated with an application-pinned SHA-256 SPKI digest;
a mismatch aborts before credentials are submitted, and certificate checks
must never be disabled as a workaround.

Connection stages:

1. Enumerate the gateway's authentication sources with SAC `0x02000002` and
   select `SAM-all`.
2. Authenticate the school account with SAC `0x02000003`.
3. Obtain the native 32-byte NC ticket.
4. Complete the captured Gateway-compatible TLS and NC authentication.
5. Create a Wintun interface and install only non-default campus routes.
6. Verify `ns.huse.cn` and `self.huse.cn` through the tunnel.

## Windows with another TUN active

The client selects a physical IPv4 uplink at the start of each session. It binds
each gateway socket to that interface and its preferred source address. SAC,
the NC data channel, session notification and heartbeat share that selection.
This avoids changing global routing for the gateway. Wintun still handles the
campus destination routes. Reconnect after switching the underlying network.

From this directory, run `cargo test --locked -p huse-vpn-core gateway_windows`
for the offline selection and loopback tests. On a Windows host with an active
physical adapter, run the following additional check with and without the other
TUN enabled. It performs a local route lookup and binds a socket without
sending packets or using a campus account.

```powershell
cargo test --locked -p huse-vpn-core local_uplink_is_bindable -- --ignored
```
