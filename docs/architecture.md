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

- `macos/MenuApp.swift` owns the menu bar icon, the code dialog, the About panel, the fixes the buttons perform and the app's lifetime under launchd.
- `macos/StatusPopover.swift` owns the native popover, visible-only refresh timer and renewal confirmation. `macos/StatusCard.swift` arranges the connection summary, actions, history and disclosure headings. `macos/StatusDetails.swift` presents matched routes, routine probes and connection readings. `macos/ConnectionHistory.swift` owns interactive time selection. `macos/DisplayPreferences.swift` stores the icon style and display interval separately from account settings. `macos/SettingsWindow.swift` owns the Settings views and their shared inner tab margins. `macos/Setup.swift` owns checklist checks, the account-save handoff and readiness to connect. Automatic SMS and notifications are optional. Enable Alerts requests macOS permission from Setup or the status panel.
- `macos/ConnectionActivity.swift` groups typed problem observations and verified outcomes. `macos/ActivityStore.swift` owns the private SQLite record and its background queue. `macos/ActivityView.swift` browses it in Settings. The existing diagnostic messages remain in memory.
- `macos/Notifications.swift` owns the policy for connection alerts and the shared macOS delivery code. Test notifications use their own identifier so they cannot clear a connection alert.
- `macos/Controller.swift` owns persistent connection intent, the five states, authentication failure handling, wake/network events, renewal and the measurements while connected.
- `macos/PathCheck.swift` checks the way to KAIST before sign-in and names the first broken link with its fix. `macos/Statistics.swift` owns bounded history, recovery/renewal accounting, delay summaries and the tunnel's byte counters.
- `macos/Credentials.swift` owns serialized file-based Keychain access. `macos/Authentication.swift` owns account preferences and private pipes to `auth_worker.py`. The Python worker reuses `kvpn_gateway.py` and `kvpn_sms.py`.
- `macos/Helper.swift` owns exactly one OpenConnect child. It signals its own child, never a caller-supplied process ID. `macos/SessionLogout.swift` owns the fixed, bounded HTTPS logout after transport cleanup.
- `macos/NetworkConfiguration.swift` validates gateway network values and performs a route transaction through `macos/SystemNetwork.swift`.
- `macos/IPC.swift` owns bounded local JSON messages and Unix socket peer checks.
- `scripts/` owns building, installation, removal and testing. `docs/usage.md` and `docs/installation.md` are the user guides. Pandoc generates their bundled HTML through `scripts/build-help.sh`. The generated HTML is not committed.

## Privilege boundary

The helper accepts `status`, `start`, `resume`, `stop` from the UID selected at installation. Its network-hook operation requires a root peer and the managed OpenConnect process identity. The helper socket directory is root-owned. The socket is accessible to the selected user. Clients verify the server's peer UID.

Requests cannot name an executable, script, destination, route, process ID or command to run. Start accepts only a bounded session cookie and remaining lifetime. The destination is fixed to `kvpn.kaist.ac.kr`. The installer copies OpenConnect and its complete dynamically linked Homebrew library chain into a root-owned directory. The compiled helper starts OpenConnect under a fixed macOS sandbox profile. The profile blocks Homebrew and user configuration reads, and restricts executable mappings to the installed runtime and macOS. It also restricts subprocesses to OpenConnect and its fixed network-hook invocation. This closes the optional plug-in loading path that copying linked libraries alone would leave open. OpenConnect starts the hook with `/bin/sh`, which on macOS hands off to bash, dash or zsh, so those read-only system shells are allowed too.

TLS verification uses a root-owned snapshot exported from the macOS System Roots keychain during the build. Default library trust stores are disabled. Homebrew certificate/configuration paths are not trusted by the privileged process. Reinstall after dependency or system-root updates. Runtime requests cannot change the sandbox profile, trusted roots or executable paths. The transport is still privileged code and is not a defense against vulnerabilities in OpenConnect or the operating system.

The profile uses Apple's deprecated `sandbox-exec` facility because this is a local installation without Developer ID provisioning. Build checks fail if the facility cannot load the runtime. Future macOS compatibility is not promised.

The privileged helper receives a session cookie through a local socket and forwards it through OpenConnect's standard input. The KAIST password stays in the user session. Passwords, cookies and codes are not arguments, persistent state or log output. The app retains one KAIST password in memory for the requested connection. Disconnect, a different account, password rejection and process exit discard it. The memory copy avoids reopening Keychain on each renewal. Background access serializes Security calls with file-based Keychain interaction disabled. Only explicit Account Save or Allow Keychain Access permits a macOS dialog. Existing access-control lists are preserved, and the app never grants other executables access. Setup checks secret readability instead of item attributes. The file-based API is deprecated but supports this locally signed app without a provisioning profile. Raw OpenConnect output is classified into fixed status messages and discarded. No Mac administrator password is handled by the program.

Repair and removal ask macOS for administrator authorization. Repair uses fixed launchd commands. Removal runs only the script installed in the root-owned helper directory, never a script from a development app or writable checkout.

This is a local single-user trust model. Processes already running as the authorized Mac user can request connection changes. It does not defend against compromise of that user account or an administrator. The locally installed Python interpreter is unprivileged, but it still participates in authentication and must be trusted.

## Network changes

The network transaction uses an IPv4 tunnel and gateway-provided routes. A full tunnel uses two half-default routes so the physical default route is retained. A host exception keeps the VPN gateway reachable outside the tunnel. Existing exact routes are not replaced. A failed addition rolls back additions recorded by this connection.

Cleanup deletes only recorded routes whose current interface and, where relevant, gateway match. DNS uses a temporary SystemConfiguration Dynamic Store key owned by the helper, as a supplemental resolver. In a split tunnel it matches only KAIST names: `kaist.ac.kr`, `248.143.in-addr.arpa` and the validated domains the gateway passes in `CISCO_DEF_DOMAIN` and `CISCO_SPLIT_DNS`. Every other name keeps using the network's own DNS. This avoids sending unrelated lookups through the KAIST resolver. Reachability and response times still depend on both networks. A full tunnel matches every name. The key disappears on helper exit. Saved Wi-Fi/Ethernet DNS, primary service DNS dictionaries and `/etc/resolv.conf` are never rewritten.

The old terminal implementation delegated to the installed `vpnc-script`, whose macOS cleanup could clear manually configured service DNS. The new implementation does not invoke that script or arbitrary `/etc/vpnc` hooks.

## States and the path to KAIST

The controller reports one of five states. `off`: no connection is requested. `connecting`: signing in, waiting for an SMS code that is read automatically, or starting the tunnel. `waiting`: something outside the Mac is missing and the app retries by itself. `needs-you` (displayed as Action required): user action is needed to continue. `connected`: the tunnel is configured and its latest KAIST DNS probe succeeded. Until the first successful probe, the state is Connecting or Waiting. A known offline path overrides cached helper status.

Before a fresh sign-in or resuming a stopped session, the controller checks the physical path. A network change can directly close and rebuild an existing transport without authentication. The path is reported in this order:

| Link | How it is checked | Typical cause and fix |
| --- | --- | --- |
| Network | The primary network service and its IPv4 address in SystemConfiguration | No network: wait. A dock on another port: name the service with the saved settings. |
| Internet | A DNS lookup and Apple's captive check (`captive.apple.com`), bound to the physical interface | A network sign-in page: open it. No DNS server or no answer: open Network Settings. |
| KVPN server | A TCP connection to `kvpn.kaist.ac.kr:443`, bound to the physical interface | Blocked or down: wait. |
| Sign-in | The authentication worker | Account, code or Messages access: the matching button. |
| Tunnel | The helper's report | The helper does not answer: Repair Installation. |
| KAIST | A DNS question bound to the actual tunnel interface, once a minute while configured | First failure: Waiting. Two consecutive failures: rebuild the transport. |

A failed physical-path check never leads to an SMS request. The probes are bounded by timeouts of a few seconds and run off the main thread. Each finding is one sentence and at most one fix. The status panel and `auto-kvpn status --json` (`fix`) expose the action. Notifications open the current panel for review. The sign-in worker passes the reason Messages could not be read (`permission`, `no-messages`, `no-sender`, `ambiguous`, `database`) with its explanation, and `kvpn_sms.py --check` gives the Setup checklist the same answer without signing in.

## Recovery and cost

The app listens for macOS power and network-path events. It checks the helper every ten seconds while awake. While the tunnel is configured it checks the supplied KAIST DNS servers within a shared five-second budget and runs one physical-network check each minute. It retains at most 1,440 samples per check, with summaries covering up to 24 hours. Routine probe rounds do not overlap. An explicit Compare Routes additionally runs two concurrent requests to the same DNS endpoint, each with a three-second deadline, bound separately to the tunnel and physical interface. Comparisons coalesce and reject obsolete results. They never request authentication or change network configuration. A connected UDP socket accepts only the requested DNS endpoint, and the response must match the question and report an answer. At most two uncancellable system resolver calls can remain outstanding. It reads the tunnel's byte counters only when the menu or the status is shown. It does not scan processes or capture traffic. Sign-in runs in a short-lived Python process. Messages is queried every two seconds only while a fresh code is pending, for at most two minutes. A whole authentication attempt has a five-minute bound. The worker checks its monotonic deadlines after reading input and before accepting a code or consent. An ended code prompt closes its dialog, and its identifier cannot submit to a new attempt.

The status item opens a transient NSPopover with one persistent hosting controller. Controller and setup callbacks push state changes to the visible view immediately. A common-mode timer copies statistics every 2, 5, 10 or 30 seconds while the panel is open, defaulting to five seconds. Closing invalidates the timer. The interval is a presentation preference in macOS UserDefaults and does not change helper polling, DNS probing, sign-in or SMS reading. Context-sensitive actions check the controller generation before acting. A displayed Disconnect always means Disconnect. Sections expand inside a scrolling viewport. History clicks retain an absolute selected time across updates and never fill unknown observations.

Controller heartbeat, probe, authentication-timeout and retry timers use common run-loop modes so native menu tracking and modal dialogs do not pause connection management. History calculations and rendering happen on visible state updates, selected-period changes and the configured visible-only display timer. There is no continuous animation loop. History keeps at most 4,096 state intervals, recovery events and renewal timestamps per collection, and 1,440 comparisons, with summaries limited to a day. Old entries are pruned as new observations arrive. Adjacent observed states coalesce. A long scheduling gap is not filled with assumed health. The live timeline, probes and comparisons are held in memory. Auto KVPN does not run continuous speed tests or send telemetry.

Saved Activity is separate from live statistics. The controller supplies typed outcomes and observation times to both. Activity uses the start when completion time is unavailable. The app writes one bounded row per renewal in the user’s SQLite database on a utility queue. Row updates retain the origin, app build, first time of each named stage, first and latest distinct issues, and observed transport stop and logout results. Repeated observations of the same stage or issue create no rows. Opening the store marks unfinished entries from the previous run as unknown and preserves a prior required action. Late updates only affect rows still present, including after Clear Activity.

Each write and its retention pruning commit together. Pruning also runs when opening the store or paging through Activity. The store retains up to 1,000 entries from the last 30 days, preserving unresolved rows before retaining the newest completed entries under the count limit. A single writer uses SQLite's rollback journal. Full auto-vacuum reclaims free pages when the store prunes or clears rows. Older files receive a one-time rebuild outside the schema migration transaction. SQLite can retain unused space within partially occupied pages. The UI fetches up to 30 rows per page and up to three recent problems. The visible statistics timer never queries the database. Storage failure leaves connection management available.

The controller subtracts elapsed time since successful authentication from the gateway's reported session lifetime. The helper reports estimated expiry and the session handoff time separately from transport start. Resume preserves the session times. The controller schedules renewal one minute before expiry, using no more than one tenth of a short session for the lead time. The menu and CLI show this schedule. **Renew Session…** requires a verified current tunnel. The popover checks the request and transport that the person saw both before and after confirmation. The controller checks them again before entering the scheduled renewal procedure. A replacement or invalidated transport makes earlier consent obsolete.

The procedure verifies credential availability before teardown. A credential failure leaves a usable tunnel open and records the renewal as needing action. The retained transport keeps its health checks, including after recovery. History and Activity receive the same connectivity observation, independent of credential readiness. A stopped session can be logged out without rebuilding its transport. The controller saves the origin when renewal begins and counts the outcome once the new tunnel passes the KAIST check. Planned renewal downtime alone does not count as a recovery.

Connection intent remains enabled during outages and errors. Missing account access, failed credentials and unsupported configurations stop automatic authentication until corrected. A session cookie already held by the helper is resumed before requesting another sign-in.

A gateway conflict pauses the existing verified worker inside its HTTPS exchange. It emits a replacement event and deadline, then accepts only an explicit boolean confirmation through its private input pipe until the whole attempt deadline. Replace Other Session continues that exchange without a second sign-in or SMS. Permission is never supplied at worker startup, persisted or inferred from an expiry time. Stop, account changes, sleep, network changes, pipe closure or expiry cancel it. Late replies cannot act on a newer request. An expired or interrupted exchange shows Sign In Again. Consent must come from the current verified exchange.

No hourly quota is applied. Retry backoff is capped at thirty seconds and restarts after a network change. Before sending an SMS request, the worker emits an event because delivery may succeed even if its HTTP response is lost. Errors and network/sleep cancellation after that point pause automatic sign-in, with an immediate Retry Now action. The failure and required action remain visible after network recovery. Explicit Retry, Connect or account changes clear the pause. The pause is in memory, so app restart can attempt the requested connection again. Normal successful renewals remain automatic. Retry is unavailable while authentication is pending.

Setup tracks required prerequisites separately from tunnel health and optional permissions. The installer writes a one-time user-owned installation notice once the system payload is installed. The app consumes it on launch and opens Setup or the status panel after its initial checks. A blocked installation cancels any unconsumed notice.

launchd starts the menu app after login and starts it again after any exit other than Quit and Disconnect: the app exits with `EX_TEMPFAIL` when macOS or another app quits it, and its LaunchAgent restarts only unsuccessful exits. A copy started outside launchd, from Finder or by `open`, starts the LaunchAgent and leaves, so only launchd's copy runs. A restarted app reconciles the helper's existing tunnel. The helper is a LaunchDaemon that launchd keeps alive.

The helper reports connected only after the network hook has configured the tunnel address and routes. OpenConnect keeps an encrypted link open even when its network script fails, so a failed hook is reported as needing the person instead.

Notification policy requests an alert for a required action or a sustained online outage. The app checks macOS authorization and banner settings, replaces stale alerts, and records the scheduling result as a fixed diagnostic. Clicking an alert opens current status. The shield uses the same state and warning colors as the panel, with a monochrome preference that preserves the symbol and its accessible description.

The icon is an operational indication, not an end-to-end reachability measurement. No transport can preserve arbitrary application sessions through every network transition. The [usage guide](usage.md#limits) states the supported limits.

## Upgrade compatibility and shutdown

The socket protocol has its own compatibility number, independent of the product version. Status includes that number and the installed helper/runtime identities. A missing or unsupported protocol stops new authentication and offers installation help. Only a complete compatible helper response can confirm Disconnected. The installer uses a read-only readiness check on the new helper before committing replacement. Rollback can restart an older helper without invoking newer command flags on it.

Preferences have a separately versioned format. The original unversioned fields are read as format 1. Unknown formats, malformed files and read errors are preserved and reported. Saving is refused until the file is recovered. Passwords remain separate in Keychain. These compatibility boundaries and release steps are described in [development](development.md).

Every intent, account or network change invalidates earlier authentication, helper-response and path-check callbacks. Saving the same account preserves its recovery and renewal identity. A healthy tunnel stays running. Repair during recovery remains an assisted outcome in both statistics and Activity. Tunnel changes also invalidate delay samples. Requests already sent to the helper remain ordered on a serial worker, so Disconnect queues Stop after an in-flight Start and waits for a confirmed stopped state. Changing accounts clears even a stopped helper session before another account can sign in.

The helper signals only its owned OpenConnect child. Transport recovery and shutdown use SIGHUP to detach. Repeated requests preserve the original eight-second force-stop deadline. For renewal or Disconnect, the helper keeps its own cookie privately until the child exits and connection-owned routes and DNS are removed. It reports the observed stop duration from a monotonic clock, process termination reason and status, and whether its grace timer sent SIGKILL. This evidence is available while logout is pending and remains available when logout finishes.

A separate ephemeral URLSession sends one GET to the fixed KAIST logout endpoint after teardown, with a 15-second request/resource timeout. It uses the same installed system-root snapshot as OpenConnect, validates the gateway hostname, disables cookie/credential storage and caching, follows no redirects, and downloads no response body. A same-origin redirect to sign-in or a successful HTTP response records request acceptance. Rejection, timeout, DNS, connection and TLS-verification failures have distinct fixed outcomes. Unclassified failures remain marked as failed. The helper status includes an optional HTTP status or Foundation URL error code alongside the existing outcome. Request acceptance and replacement tunnel verification are separate observations.

OpenConnect's NC logout closes its tunnel connection before opening HTTPS for logout. Doing the request separately after cleanup avoids depending on a stopped tunnel for routing or DNS, and gives HTTP logout its own timeout instead of the child process's shutdown deadline. The helper remains in stopping state through logout, so a fresh sign-in cannot race it. Only the helper's own session cookie is used. Other-session confirmation remains explicit.

On helper shutdown, route cleanup and logout are best effort within launchd's ten-second exit limit. An upgrade can still leave a gateway session requiring confirmation. The retained journal lets the next helper retry cleanup. Removal does not erase an incomplete journal.
