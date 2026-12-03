# Architecture and security

Auto KVPN has one connection controller in the logged-in user's menu app. The command client requests operations from that same controller. The system helper owns the tunnel and network changes. The authentication worker exists only during sign-in.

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

- `macos/MenuApp.swift` owns native menu controls, account/code dialogs, the About window and the action buttons.
- `macos/Notifications.swift` decides when the person is interrupted and delivers macOS notifications.
- `macos/Controller.swift` owns persistent connection intent, authentication limits, wake/network events and renewal.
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

Cleanup deletes only recorded routes whose current interface and, where relevant, gateway match. DNS uses a temporary SystemConfiguration Dynamic Store key owned by the helper. The key disappears on helper exit. Saved Wi-Fi/Ethernet DNS, primary service DNS dictionaries and `/etc/resolv.conf` are never rewritten.

The old terminal implementation delegated to the installed `vpnc-script`, whose macOS cleanup could clear manually configured service DNS. The new implementation does not invoke that script or arbitrary `/etc/vpnc` hooks.

## Recovery and cost

The app listens for macOS power and network-path events. It checks the helper every ten seconds while awake. It does not scan all processes or continuously sample traffic. Sign-in runs in a short-lived Python process. Messages is queried every two seconds only while a fresh code is pending, for at most two minutes. A whole authentication attempt has a five-minute bound.

Connection intent remains enabled during outages and errors. Missing account access, failed credentials and unsupported configurations stop automatic authentication until corrected. An existing gateway session is resumed before requesting another sign-in. Retry backoff is capped at thirty seconds. Fresh sign-ins have an independent three-per-hour limit. The app starts after user login. A crash restarts the app through launchd and reconciles the helper's existing tunnel.

The helper reports connected only after the network hook has configured the tunnel address and routes. OpenConnect keeps an encrypted link open even when its network script fails, so a failed hook is reported as action needed instead. Every state the controller reports may carry one user action: open the Full Disk Access settings, open Messages or open Account Settings. The menu, notifications and `auto-kvpn status --json` (`action`) name the same action. The sign-in worker passes the reason Messages could not be read (`permission`, `no-messages`, `no-sender`, `ambiguous`, `database`) with its explanation, instead of a generic failure.

Notifications appear only when the person must act, or when a requested connection has been down for five minutes while the Mac is online. Time offline does not count. A healthy connection clears them.

The icon is an operational indication, not an end-to-end reachability measurement. No transport can preserve arbitrary application sessions through every network transition. The README states the supported limits.
