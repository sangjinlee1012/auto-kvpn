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
- For a server reached over IPv4, it adds a host route to the server through the physical router first, because KAIST's 143.248.0.0/16 covers the server. Before each OpenConnect reconnection (`attempt-reconnect`) it points that route at the current network's router, as vpnc-script does.
- The server's address is the one OpenConnect connected to (`VPNGATEWAY`), held as `ServerAddress`: IPv4, or IPv6 on a network that reaches the server over IPv6. See [The server address](#the-server-address).
- A full tunnel uses two half-default routes, so the physical default route stays.
- Each route is written to the journal `/var/run/auto-kvpn-helper/routes.json` before it is added. The table read afterwards must show every recorded route as intended. The exit status of route(8) is not trusted, because it can exit zero after a routing-socket error.
- Cleanup deletes only recorded routes that the table still shows unchanged, and keeps the record until a later read shows the route gone. Unreadable or corrupt ownership is kept, never treated as empty. Transient failures are retried with a capped delay, also after Disconnect.
- A failed disconnect hook and a successful cleanup and logout by the helper are separate observations. The hook's failure is recorded, and a renewal continues when the helper's own cleanup is verified.

DNS is a supplemental resolver in a temporary SystemConfiguration Dynamic Store key owned by the helper. In a split tunnel it matches only KAIST names: `kaist.ac.kr`, `248.143.in-addr.arpa` and the validated domains the gateway sends. In a full tunnel it matches every name. The key disappears with the helper. Saved Wi-Fi and Ethernet DNS and `/etc/resolv.conf` are never written.

After a Stop, a separate HTTPS request logs the session out, once the transport has ended and its routes and DNS are removed, so the logout does not depend on a closing tunnel. It has its own 15-second timeout, follows no redirects and records a fixed outcome with any HTTP status or URL error.

### The server address

The tunnel is IPv4: OpenConnect runs with `--disable-ipv6`, the hook refuses an IPv6 address inside the tunnel, and every route the helper installs is IPv4. The path to the server outside the tunnel can be either family. On an IPv6-only network with NAT64 (RFC 6146), such as a phone hotspot of a Korean carrier, the network's DNS answers with the server's IPv4 address behind an IPv6 prefix, `64:ff9b::8ff8:75a5` for 143.248.117.165, and OpenConnect connects there. Such a network often has 464XLAT (RFC 6877) as well: macOS's translator (the CLAT) gives the interface `192.0.0.2` from the block 192.0.0.0/29 (RFC 7335) and an IPv4 default route through `192.0.0.1`, and turns the IPv4 packets sent that way into IPv6.

The hook's `VPNGATEWAY` is therefore a `ServerAddress` in [`NetworkConfiguration.swift`](../macos/Helper/NetworkConfiguration.swift), validated before any change: a dotted IPv4 address, or IPv6 text that `inet_pton` takes whole, with only hexadecimal digits, colons and dots, no zone index and at most four digits a group. Unspecified, loopback, link-local, multicast and IPv4-mapped addresses are refused. An IPv6 address is kept in `inet_ntop`'s one spelling.

What depends on the family:

- **IPv4 server.** A host route keeps it on the physical network, recorded in the journal as the one `host` record, repaired before each `attempt-reconnect`, checked in the table after setup and removed by cleanup. On a 464XLAT network that route leads to `192.0.0.1`, and the CLAT carries it.
- **IPv6 server.** No route of the helper can capture it, so there is no server route: no journal record, nothing to check after setup, and `attempt-reconnect` logs that it needs none. OpenConnect reconnects to the address it first reached, so a transport keeps its server's family through network moves. A move to a network without IPv6 fails OpenConnect's own reconnection, and the app's rebuild after the network change starts a transport that looks the server up again.

The hand-over file holds no route, and the next helper's cleanup reads the journal, so neither depends on the family. The IPv6 routing table is never read or changed. On an IPv6-only network a split tunnel sends KAIST's networks into the tunnel and all other IPv4 traffic to the CLAT. A full tunnel sends all IPv4 traffic into the tunnel, and IPv6 traffic leaves through the network in both cases, as on any network with IPv6.

## Upgrades keep the session

Before the installer stops the installed helper, it asks that helper to hand over. The helper writes the session cookie and its times to `/var/run/auto-kvpn-helper/session.json`, readable by root only, and closes OpenConnect without a logout. The new helper reads and deletes the file at start. It ignores a file that is not a private root-owned regular file, that was written before the Mac last started or more than ten minutes ago, or whose session has expired or claims more than ten hours ([`SessionHandoff.swift`](../macos/Helper/SessionHandoff.swift)). The restarted app then finds a held session and resumes it. Disconnect, removal and a restart of the Mac do not hand over, so they log out.
