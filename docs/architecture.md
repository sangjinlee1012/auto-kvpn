# Architecture and security

Auto KVPN has one connection controller in the logged-in user's menu app. The command client requests operations from that same controller. The system helper owns the tunnel and network changes. The authentication worker exists only during sign-in. launchd owns the lifetime of both the helper (a LaunchDaemon) and the menu app (a LaunchAgent).

```mermaid
flowchart LR
  Menu[Menu app] --> Controller[Connection controller]
  CLI[auto-kvpn command] --> Controller
  Controller --> Auth[Unprivileged authentication worker]
  Controller --> Helper[Installed root helper]
  Auth --> KAIST[KAIST HTTPS sign-in services]
  Helper --> OC[Installed OpenConnect]
  OC --> Hook[Validated network hook]
  Hook --> Helper
```

## Ownership

- `macos/MenuApp.swift` owns the menu, the code dialog, the About panel, the fixes the buttons perform and the app's lifetime under launchd.
- `macos/StatusCard.swift` draws the card at the top of the menu. `macos/SettingsWindow.swift` owns the Settings window: the Setup checklist, the account form and the activity list.
- `macos/Notifications.swift` decides when the person is interrupted and delivers macOS notifications.
- `macos/Controller.swift` owns persistent connection intent, the five states, authentication limits, wake/network events, renewal and the measurements while connected.
- `macos/PathCheck.swift` checks the way to KAIST before sign-in and names the first broken link with its fix. `macos/Statistics.swift` keeps the last hour of delays, today's interruptions and the tunnel's byte counters.
- `macos/Authentication.swift` owns Keychain operations and private pipes to `auth_worker.py`. The Python worker reuses `kvpn_gateway.py` and `kvpn_sms.py`.
- `macos/Helper.swift` owns exactly one OpenConnect child. It signals its own child, never a caller-supplied process ID.
- `macos/NetworkConfiguration.swift` validates gateway network values and performs a route transaction through `macos/SystemNetwork.swift`.
- `macos/IPC.swift` owns bounded local JSON messages and Unix socket peer checks.
- `scripts/` owns building, installation, removal and testing.

## Privilege boundary

The helper accepts `status`, `start`, `resume`, `stop` from the UID selected at installation. Its network-hook operation requires a root peer and the managed OpenConnect process identity. The helper socket directory is root-owned. The socket is accessible to the selected user. Clients verify the server's peer UID.

Requests cannot name an executable, script, destination, route, process ID or command to run. Start accepts only a bounded session cookie and lifetime. The destination is fixed to `kvpn.kaist.ac.kr`. The installer copies OpenConnect and its complete dynamically linked Homebrew library chain into a root-owned directory. The compiled helper starts OpenConnect under a fixed macOS sandbox profile. The profile blocks Homebrew and user configuration reads, and restricts executable mappings to the installed runtime and macOS. It also restricts subprocesses to OpenConnect and its fixed network-hook invocation. This closes the optional plug-in loading path that copying linked libraries alone would leave open. OpenConnect starts the hook with `/bin/sh`, which on macOS hands off to bash, dash or zsh, so those read-only system shells are allowed too.

TLS verification uses a root-owned snapshot exported from the macOS System Roots keychain during the build. Default library trust stores are disabled. Homebrew certificate/configuration paths are not trusted by the privileged process. Reinstall after dependency or system-root updates. Runtime requests cannot change the sandbox profile, trusted roots or executable paths. The transport is still privileged code and is not a defense against vulnerabilities in OpenConnect or the operating system.

The profile uses Apple's deprecated `sandbox-exec` facility because this is a local installation without Developer ID provisioning. Build checks fail if the facility cannot load the runtime. Future macOS compatibility is not promised.

The privileged helper receives a session cookie through a local socket and forwards it through OpenConnect's standard input. The KAIST password stays in the user session. Passwords, cookies and codes are not arguments, persistent state or log output. Raw OpenConnect output is classified into fixed status messages and discarded. No Mac administrator password is handled by the program.

This is a local single-user trust model. Processes already running as the authorized Mac user can request connection changes. It does not defend against compromise of that user account or an administrator. The locally installed Python interpreter is unprivileged, but it still participates in authentication and must be trusted.

## Network changes

The network transaction uses an IPv4 tunnel and gateway-provided routes. A full tunnel uses two half-default routes so the physical default route is retained. A host exception keeps the VPN gateway reachable outside the tunnel. Existing exact routes are not replaced. A failed addition rolls back additions recorded by this connection.

Cleanup deletes only recorded routes whose current interface and, where relevant, gateway match. DNS uses a temporary SystemConfiguration Dynamic Store key owned by the helper, as a supplemental resolver. In a split tunnel it matches only KAIST names: `kaist.ac.kr`, `248.143.in-addr.arpa` and the validated domains the gateway passes in `CISCO_DEF_DOMAIN` and `CISCO_SPLIT_DNS`. Every other name keeps using the network's own DNS. KAIST's DNS refuses outside clients, so this is the only way it answers KAIST names, and sending other names there made them slower and gave content servers far from the Mac. A full tunnel matches every name. The key disappears on helper exit. Saved Wi-Fi/Ethernet DNS, primary service DNS dictionaries and `/etc/resolv.conf` are never rewritten.

The old terminal implementation delegated to the installed `vpnc-script`, whose macOS cleanup could clear manually configured service DNS. The new implementation does not invoke that script or arbitrary `/etc/vpnc` hooks.

## States and the path to KAIST

The controller reports one of five states. `off`: no connection is requested. `connecting`: signing in, waiting for an SMS code that is read automatically, or starting the tunnel. `waiting`: something outside the Mac is missing and the app retries by itself. `needs-you`: only the person can fix the cause. `connected`: the tunnel is configured.

Before each sign-in or resume, the path check looks at the links in order and stops at the first broken one:

| Link | How it is checked | Typical cause and fix |
| --- | --- | --- |
| Network | The primary network service and its IPv4 address in SystemConfiguration | No network: wait. A dock on another port: name the service with the saved settings. |
| Internet | A DNS lookup and Apple's captive check (`captive.apple.com`), bound to the physical interface | A network sign-in page: open it. No DNS server or no answer: open Network Settings. |
| KVPN server | A TCP connection to `kvpn.kaist.ac.kr:443`, bound to the physical interface | Blocked or down: wait. |
| Sign-in | The authentication worker | Account, code or Messages access: the matching button. |
| Tunnel | The helper's report | The helper does not answer: Repair Installation. |
| KAIST | A DNS question to the tunnel's DNS server, once a minute while connected | Silent after answering on this tunnel: rebuild the tunnel. |

A failing link never leads to an SMS request. The probes are bounded by timeouts of a few seconds and run off the main thread. Each finding is one sentence and at most one fix. The menu, the notifications and `auto-kvpn status --json` (`fix`) offer the same fix. The sign-in worker passes the reason Messages could not be read (`permission`, `no-messages`, `no-sender`, `ambiguous`, `database`) with its explanation, and `kvpn_sms.py --check` gives the Setup checklist the same answer without signing in.

## Recovery and cost

The app listens for macOS power and network-path events. It checks the helper every ten seconds while awake. While connected it sends one DNS question to KAIST and one captive check each minute, and keeps the last sixty results. It reads the tunnel's byte counters only when the menu or the status is shown. It does not scan processes or capture traffic. Sign-in runs in a short-lived Python process. Messages is queried every two seconds only while a fresh code is pending, for at most two minutes. A whole authentication attempt has a five-minute bound.

Connection intent remains enabled during outages and errors. Missing account access, failed credentials and unsupported configurations stop automatic authentication until corrected. An existing gateway session is resumed before requesting another sign-in. Retry backoff is capped at thirty seconds and restarts after a network change. Fresh sign-ins have an independent three-per-hour limit.

launchd starts the menu app after login and starts it again after any exit other than Quit and Disconnect: the app exits with `EX_TEMPFAIL` when macOS or another app quits it, and its LaunchAgent restarts only unsuccessful exits. A copy started outside launchd, from Finder or by `open`, starts the LaunchAgent and leaves, so only launchd's copy runs. A restarted app reconciles the helper's existing tunnel. The helper is a LaunchDaemon that launchd keeps alive.

The helper reports connected only after the network hook has configured the tunnel address and routes. OpenConnect keeps an encrypted link open even when its network script fails, so a failed hook is reported as needing the person instead.

Notifications appear when the person must act, after a cause's own delay for network causes, or when a requested connection has been down for five minutes while the Mac is online. Time without any network does not count. A healthy connection clears them.

The icon is an operational indication, not an end-to-end reachability measurement. No transport can preserve arbitrary application sessions through every network transition. The README states the supported limits.
