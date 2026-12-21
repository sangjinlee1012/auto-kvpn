# 5. Building Block View

The programs Auto KVPN installs and starts, then the two that hold its logic: the connection machine inside the menu app, and the root helper. [Chapter 6](06-runtime-view.md) shows them at work.

## Whitebox Overall System

Auto KVPN installs three programs, the menu app, the root helper and the command, and they start two more, the sign-in worker and OpenConnect.

```mermaid
flowchart LR
  CLI[auto-kvpn command] -->|app socket| App
  subgraph App[Menu app, user session]
    Runner[Controller] --> Machine[Connection machine]
  end
  App -->|pipes| Worker[Sign-in worker, Python]
  Worker -->|HTTPS| KAIST[KAIST sign-in]
  Worker -->|read only| Messages[(Messages database)]
  App -->|helper socket| Helper[Root helper]
  Helper --> OC[OpenConnect, sandboxed]
  OC -->|network hook| Helper
```

**Motivation.** The parts split by privilege and lifetime. The menu app runs as the user, holds the password and decides. The root helper does only fixed operations as root ([Split privilege between the app and a fixed-operation helper](decisions/0002-split-privilege-between-the-app-and-a-fixed-operation-helper.md)), and can keep a session while the app restarts. The sign-in worker lives for one sign-in attempt, and OpenConnect for one transport.

**Contained building blocks:**

| Program | Runs as | Lifetime | Source | Does |
| --- | --- | --- | --- | --- |
| Menu app `AutoKVPN` | The logged-in user | A LaunchAgent: started at login, restarted after any exit except **Quit** | [`macos/App/`](../../macos/App) | Holds the connection machine, the status panel and window, Settings, Activity and the Keychain password. Decides everything. |
| Root helper `AutoKVPNHelper` | root | A LaunchDaemon that launchd keeps alive | [`macos/Helper/`](../../macos/Helper) | Owns the one OpenConnect process, the tunnel's routes and DNS, and the logout. Decides nothing about when to connect. |
| Command `auto-kvpn` | The calling user | One request | [`macos/Client/`](../../macos/Client) | Sends a fixed operation to the app and prints the reply. |
| Sign-in worker `auth_worker.py` | The logged-in user | One sign-in attempt | [`auth_worker.py`](../../signin/auth_worker.py), [`kvpn_gateway.py`](../../signin/kvpn_gateway.py), [`kvpn_sms.py`](../../signin/kvpn_sms.py) | Signs in to KAIST over HTTPS, reads the SMS code from Messages or receives a typed one, and returns a session cookie. |
| OpenConnect | root, under a sandbox profile | One transport | Copied from Homebrew at build time | Carries the tunnel. Runs the helper as its network hook. |

Code shared by the app, the helper and the command, such as the socket framing, the helper protocol and the retry policy, is in [`macos/Shared/`](../../macos/Shared). The [folder README](../../macos/README.md) lists the folders.

### Important Interfaces

- **App and helper**: one line of JSON per request and per reply over the Unix socket `/var/run/auto-kvpn-helper/control.sock`, in the typed [helper protocol](#the-helper-protocol). The socket's directory is root's, the socket is open to the installing user only, and each side checks the other's user ID.
- **Command and app**: one line of JSON over `~/Library/Application Support/auto-kvpn/control.sock`. The operations are `connect`, `disconnect`, `status` and `activity`.
- **App and worker**: the worker's standard input and output, one JSON message per line. The app sends the account, the password and later a typed code or consent to replace another session. The worker sends progress and the session. Its standard error reaches the diagnostic messages as names only (`WorkerEnd`).
- **OpenConnect and helper**: OpenConnect runs the helper's network-hook mode, which hands the tunnel's addresses and routes to the running helper over the helper socket. Only a root peer that is the helper's own OpenConnect process may send it.

## Level 2

The two building blocks of level 1 that hold the logic.

### White Box: the connection machine

Every decision about the connection is made by one value, `Machine`, and one function, `Machine.handle(event, at: now) -> [Effect]`. It changes the machine and returns the work to do, but performs nothing, so a test checks any decision without a helper, a worker or a timer.

| Part | Source | Role |
| --- | --- | --- |
| State | [`ConnectionState.swift`](../../macos/App/ConnectionState.swift) | What the connection is doing, and the facts known about the helper and the Mac |
| Events and effects | [`ConnectionEvent.swift`](../../macos/App/ConnectionEvent.swift) | Everything that can change the machine, and everything it can ask for |
| Transitions | [`ConnectionMachine.swift`](../../macos/App/ConnectionMachine.swift), [`SignInTransitions.swift`](../../macos/App/SignInTransitions.swift), [`TunnelTransitions.swift`](../../macos/App/TunnelTransitions.swift) | The rules, grouped by phase |
| Runner | [`Controller.swift`](../../macos/App/Controller.swift) | Turns callbacks into events and executes effects |
| Display | [`ConnectionDisplay.swift`](../../macos/App/ConnectionDisplay.swift) | What the person sees, derived from the machine |

#### State

The machine holds the connection in one of three regions, Off, Disconnecting and Requested, and while requested in one phase, such as Signing in or Connected. [The connection's states and controls](06-runtime-view.md) explains each region and phase, the controls each state offers, and the diagram of the states that the tests generate from the code.

Beside the connection, the machine keeps facts that every event may update in any state: the helper's last status, its protocol compatibility and how many polls in a row went unanswered, and whether the Mac is awake and online. Data lives only in the state that uses it: a sign-in's deadline only inside Signing in, a retry time only inside Waiting or Recovering, so leaving a state drops them.

#### Events and effects

Events come from four sources:

- **The person and the command**: Connect, Disconnect, Retry Now, Renew Session, Replace Other Session, a typed code, Save in Account settings, Allow Keychain Access, Compare Routes, and a refresh when the panel opens.
- **Results of effects**: a helper reply, a worker message or its end, a path report, a KAIST probe result, a route comparison, a password read.
- **macOS**: a network change, sleep and wake.
- **The clock**: one tick when the machine's next deadline arrives.

Effects ask the outside world to act: send a helper request, start, feed or cancel the worker, read or forget the password, check the path, probe KAIST, compare routes, add a statistics sample, or change an Activity row.

#### Readiness

What the app needs from the Mac and the iPhone is one value, `Readiness` in [`Readiness.swift`](../../macos/App/Readiness.swift). Setup shows its six items and the panel a summary of their problems, so the two cannot disagree. It is derived from the machine's helper link and credential, kept current by the machine's own status poll, and one check round: a silent Keychain check, one `kvpn_sms.py --check`, which reports the newest KVPN text's time and never its words, and one read of the notification settings. With a typed code delivery (`CodeDelivery` in [`CodeDelivery.swift`](../../macos/App/CodeDelivery.swift), the **Verification code** setting) the round skips Messages and the worker accepts only a typed code. `Machine.requestedText` records whether the text of the last automatic code wait arrived.

### White Box: the root helper

The root helper `AutoKVPNHelper` owns the one OpenConnect process, the tunnel's routes and DNS, and the logout. This section says what the app may ask it and how it changes the network. [Upgrades keep the session](06-runtime-view.md#upgrades-keep-the-session) shows how it keeps a session through an upgrade.

#### The helper protocol

The app and the helper exchange the types of [`HelperProtocol.swift`](../../macos/Shared/HelperProtocol.swift), which the app, the helper and the test fakes all compile, so a renamed field fails to build.

- **Requests** are fixed operations: `status`, `start` with a session grant (a bounded cookie and its remaining lifetime), `resume`, `stop`, `hand-over` and the network hook's values. None can name a program, a server, a route or a process. Requests are decoded with exact keys, so an unknown field is refused.
- **Status** reports the transport phase (stopped, starting, connected, reconnecting, stopping or logging out), the tunnel's interface, address, DNS and route scope, the session's times, the network condition (clean, failed, or failed with cleanup pending), the evidence of the last stop and logout, and the installed build.
- **Refusals** are fixed codes: invalid request, unsupported operation, not permitted, session required, operation failed.

The protocol carries its own `major.minor` version, independent of the product version. A reader accepts its own major version with any minor version, because a minor version only adds optional fields. Another major version, or a reply without a version, is refused by name: the app shows that the helper is incompatible, starts no sign-in, and offers installation help. Dates are ISO 8601 in UTC.

The helper keeps its own state in one private value, from which the reported phase is derived. It owns exactly one OpenConnect child and signals only that child: SIGHUP to close the transport without OpenConnect's own logout, and SIGKILL if it has not exited after eight seconds. While a network hook or cleanup runs, status is answered from the latest state, so a slow hook never looks like a dead helper.

#### The helper's network changes

[`NetworkConfiguration.swift`](../../macos/Helper/NetworkConfiguration.swift) applies the gateway's IPv4 routes as one transaction:

- It reads the kernel routing table once before and once after the changes ([`RoutingTable.swift`](../../macos/Helper/RoutingTable.swift)). An existing route to a pushed network, an IPv6 tunnel address or an excluded route is a conflict, and nothing is installed.
- For a server reached over IPv4, it adds a host route to the server through the physical router first, because KAIST's 143.248.0.0/16 covers the server. Before each OpenConnect reconnection (`attempt-reconnect`) it points that route at the current network's router, as vpnc-script does.
- The server's address is the one OpenConnect connected to (`VPNGATEWAY`), held as `ServerAddress`: IPv4, or IPv6 on a network that reaches the server over IPv6. See [The server address](#the-server-address).
- A full tunnel uses two half-default routes, so the physical default route stays.
- Each route is written to the journal `/var/run/auto-kvpn-helper/routes.json` before it is added. The table read afterwards must show every recorded route as intended. The exit status of route(8) is not trusted, because it can exit zero after a routing-socket error.
- Cleanup deletes only recorded routes that the table still shows unchanged, and keeps the record until a later read shows the route gone. Unreadable or corrupt ownership is kept, never treated as empty. Transient failures are retried with a capped delay, also after Disconnect.
- A failed disconnect hook and a successful cleanup and logout by the helper are separate observations. The hook's failure is recorded, and a renewal continues when the helper's own cleanup is verified.

DNS is a supplemental resolver in a temporary SystemConfiguration Dynamic Store key owned by the helper. In a split tunnel it matches only KAIST names: `kaist.ac.kr`, `248.143.in-addr.arpa` and the validated domains the gateway sends. In a full tunnel it matches every name. The key disappears with the helper. Saved Wi-Fi and Ethernet DNS and `/etc/resolv.conf` are never written.

After a Stop, a separate HTTPS request logs the session out, once the transport has ended and its routes and DNS are removed, so the logout does not depend on a closing tunnel. It has its own 15-second timeout, follows no redirects and records a fixed outcome with any HTTP status or URL error.

##### The server address

The tunnel is IPv4: OpenConnect runs with `--disable-ipv6`, the hook refuses an IPv6 address inside the tunnel, and every route the helper installs is IPv4. The path to the server outside the tunnel can be either family. On an IPv6-only network with NAT64 (RFC 6146), such as a phone hotspot of a Korean carrier, the network's DNS answers with the server's IPv4 address behind an IPv6 prefix, `64:ff9b::8ff8:75a5` for 143.248.117.165, and OpenConnect connects there. Such a network often has 464XLAT (RFC 6877) as well: macOS's translator (the CLAT) gives the interface `192.0.0.2` from the block 192.0.0.0/29 (RFC 7335) and an IPv4 default route through `192.0.0.1`, and turns the IPv4 packets sent that way into IPv6.

The hook's `VPNGATEWAY` is therefore a `ServerAddress` in [`NetworkConfiguration.swift`](../../macos/Helper/NetworkConfiguration.swift), validated before any change: a dotted IPv4 address, or IPv6 text that `inet_pton` takes whole, with only hexadecimal digits, colons and dots, no zone index and at most four digits a group. Unspecified, loopback, link-local, multicast and IPv4-mapped addresses are refused. An IPv6 address is kept in `inet_ntop`'s one spelling.

What depends on the family:

- **IPv4 server.** A host route keeps it on the physical network, recorded in the journal as the one `host` record, repaired before each `attempt-reconnect`, checked in the table after setup and removed by cleanup. On a 464XLAT network that route leads to `192.0.0.1`, and the CLAT carries it.
- **IPv6 server.** No route of the helper can capture it, so there is no server route: no journal record, nothing to check after setup, and `attempt-reconnect` logs that it needs none. OpenConnect reconnects to the address it first reached, so a transport keeps its server's family through network moves. A move to a network without IPv6 fails OpenConnect's own reconnection, and the app's rebuild after the network change starts a transport that looks the server up again.

The hand-over file holds no route, and the next helper's cleanup reads the journal, so neither depends on the family. The IPv6 routing table is never read or changed. On an IPv6-only network a split tunnel sends KAIST's networks into the tunnel and all other IPv4 traffic to the CLAT. A full tunnel sends all IPv4 traffic into the tunnel, and IPv6 traffic leaves through the network in both cases, as on any network with IPv6.
