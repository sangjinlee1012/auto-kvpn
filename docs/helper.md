# The root helper

This page explains the root helper `AutoKVPNHelper` for a developer: what the app may ask it, how it changes routes and DNS, and how it keeps the session through an upgrade. [Architecture and security](architecture.md) explains how the helper fits with the app, the command and the sign-in worker.

## The helper protocol

The app and the helper exchange the types of [`HelperProtocol.swift`](../macos/Shared/HelperProtocol.swift), which the app, the helper and the test fakes all compile, so a renamed field fails to build.

- **Requests** are fixed operations: `status`, `start` with a session grant (a bounded cookie and its remaining lifetime), `resume`, `stop`, `hand-over` and the network hook's values. None can name a program, a server, a route or a process. Requests are decoded with exact keys, so an unknown field is refused.
- **Status** reports the transport phase (stopped, starting, connected, reconnecting, stopping or logging out), the tunnel's interface, address, DNS and route scope, the session's times, the network condition (clean, failed, or failed with cleanup pending), the evidence of the last stop and logout, and the installed build.
- **Refusals** are fixed codes: invalid request, unsupported operation, not permitted, session required, operation failed.

The protocol carries its own `major.minor` version, independent of the product version. A reader accepts its own major version with any minor version, because a minor version only adds optional fields. Another major version, or a reply without a version, is refused by name: the app shows that the helper is incompatible, starts no sign-in, and offers installation help. Dates are ISO 8601 in UTC.

The helper keeps its own state in one private value, from which the reported phase is derived. It owns exactly one OpenConnect child and signals only that child: SIGHUP to close the transport without OpenConnect's own logout, and SIGKILL if it has not exited after eight seconds. While a network hook or cleanup runs, status is answered from the latest state, so a slow hook never looks like a dead helper.

## The helper's network changes

[`NetworkConfiguration.swift`](../macos/Helper/NetworkConfiguration.swift) applies the gateway's IPv4 routes as one transaction:

- It reads the kernel routing table once before and once after the changes ([`RoutingTable.swift`](../macos/Helper/RoutingTable.swift)). An existing route to a pushed network, an IPv6 tunnel address or an excluded route is a conflict, and nothing is installed.
- It adds a host route to the VPN server through the physical router first, because KAIST's 143.248.0.0/16 covers the server. Before each OpenConnect reconnection (`attempt-reconnect`) it points that route at the current network's router, as vpnc-script does.
- A full tunnel uses two half-default routes, so the physical default route stays.
- Each route is written to the journal `/var/run/auto-kvpn-helper/routes.json` before it is added. The table read afterwards must show every recorded route as intended. The exit status of route(8) is not trusted, because it can exit zero after a routing-socket error.
- Cleanup deletes only recorded routes that the table still shows unchanged, and keeps the record until a later read shows the route gone. Unreadable or corrupt ownership is kept, never treated as empty. Transient failures are retried with a capped delay, also after Disconnect.
- A failed disconnect hook and a successful cleanup and logout by the helper are separate observations. The hook's failure is recorded, and a renewal continues when the helper's own cleanup is verified.

DNS is a supplemental resolver in a temporary SystemConfiguration Dynamic Store key owned by the helper. In a split tunnel it matches only KAIST names: `kaist.ac.kr`, `248.143.in-addr.arpa` and the validated domains the gateway sends. In a full tunnel it matches every name. The key disappears with the helper. Saved Wi-Fi and Ethernet DNS and `/etc/resolv.conf` are never written.

After a Stop, a separate HTTPS request logs the session out, once the transport has ended and its routes and DNS are removed, so the logout does not depend on a closing tunnel. It has its own 15-second timeout, follows no redirects and records a fixed outcome with any HTTP status or URL error.

## Upgrades keep the session

Before the installer stops the installed helper, it asks that helper to hand over. The helper writes the session cookie and its times to `/var/run/auto-kvpn-helper/session.json`, readable by root only, and closes OpenConnect without a logout. The new helper reads and deletes the file at start. It ignores a file that is not a private root-owned regular file, that was written before the Mac last started or more than ten minutes ago, or whose session has expired or claims more than ten hours ([`SessionHandoff.swift`](../macos/Helper/SessionHandoff.swift)). The restarted app then finds a held session and resumes it. Disconnect, removal and a restart of the Mac do not hand over, so they log out.
