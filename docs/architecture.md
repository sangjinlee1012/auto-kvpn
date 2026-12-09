# Architecture and security

This page explains how Auto KVPN is built, for a developer new to the code. The [requirements](requirements/index.md) say what the program must do, and the [development guide](development.md) how it is checked.

## Processes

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

| Program | Runs as | Lifetime | Source | Does |
| --- | --- | --- | --- | --- |
| Menu app `AutoKVPN` | The logged-in user | A LaunchAgent: started at login, restarted after any exit except **Quit** | [`macos/App/`](../macos/App/) | Holds the connection machine, the status panel and window, Settings, Activity and the Keychain password. Decides everything. |
| Root helper `AutoKVPNHelper` | root | A LaunchDaemon that launchd keeps alive | [`macos/Helper/`](../macos/Helper/) | Owns the one OpenConnect process, the tunnel's routes and DNS, and the logout. Decides nothing about when to connect. |
| Command `auto-kvpn` | The calling user | One request | [`macos/Client/`](../macos/Client/) | Sends a fixed operation to the app and prints the reply. |
| Sign-in worker `auth_worker.py` | The logged-in user | One sign-in attempt | [`auth_worker.py`](../signin/auth_worker.py), [`kvpn_gateway.py`](../signin/kvpn_gateway.py), [`kvpn_sms.py`](../signin/kvpn_sms.py) | Signs in to KAIST over HTTPS, reads the SMS code from Messages or receives a typed one, and returns a session cookie. |
| OpenConnect | root, under a sandbox profile | One transport | Copied from Homebrew at build time | Carries the tunnel. Runs the helper as its network hook. |

Code shared by the app, the helper and the command, such as the socket framing, the helper protocol and the retry policy, is in [`macos/Shared/`](../macos/Shared/). The [folder README](../macos/README.md) lists the folders.

### How they talk

- **App and helper**: one line of JSON per request and per reply over the Unix socket `/var/run/auto-kvpn-helper/control.sock`, in the typed [helper protocol](helper.md#the-helper-protocol). The socket's directory is root's, the socket is open to the installing user only, and each side checks the other's user ID.
- **Command and app**: one line of JSON over `~/Library/Application Support/auto-kvpn/control.sock`. The operations are `connect`, `disconnect`, `status` and `activity`.
- **App and worker**: the worker's standard input and output, one JSON message per line. The app sends the account, the password and later a typed code or consent to replace another session. The worker sends progress and the session. Its standard error reaches the diagnostic messages as names only (`WorkerEnd`).
- **OpenConnect and helper**: OpenConnect runs the helper's network-hook mode, which hands the tunnel's addresses and routes to the running helper over the helper socket. Only a root peer that is the helper's own OpenConnect process may send it.

## The connection machine

Every decision about the connection is made by one value, `Machine`, and one function, `Machine.handle(event, at: now) -> [Effect]`. It changes the machine and returns the work to do, but performs nothing, so a test checks any decision without a helper, a worker or a timer.

| Part | Source | Role |
| --- | --- | --- |
| State | [`ConnectionState.swift`](../macos/App/ConnectionState.swift) | What the connection is doing, and the facts known about the helper and the Mac |
| Events and effects | [`ConnectionEvent.swift`](../macos/App/ConnectionEvent.swift) | Everything that can change the machine, and everything it can ask for |
| Transitions | [`ConnectionMachine.swift`](../macos/App/ConnectionMachine.swift), [`SignInTransitions.swift`](../macos/App/SignInTransitions.swift), [`TunnelTransitions.swift`](../macos/App/TunnelTransitions.swift) | The rules, grouped by phase |
| Runner | [`Controller.swift`](../macos/App/Controller.swift) | Turns callbacks into events and executes effects |
| Display | [`ConnectionDisplay.swift`](../macos/App/ConnectionDisplay.swift) | What the person sees, derived from the machine |

### State

The machine holds the connection in exactly one of three regions:

- **Off**: no connection is requested, and the helper has confirmed that no transport or session remains, that routes and DNS are removed and that the logout finished.
- **Disconnecting**: no connection is requested, and the helper has not confirmed all of that yet.
- **Requested**: a connection is requested and saved. A *phase* says what happens now.

| Phase | What happens | Shown as |
| --- | --- | --- |
| Observing | Waiting for one helper status before deciding, after launch, Connect, wake, or a helper that answers again | Connecting, or Renewing during a renewal |
| Checking path | Checking network, internet and the KVPN server before a sign-in or resume | Connecting, or Renewing during a renewal |
| Reading password | Reading the password from Keychain without a dialog | Connecting, or Renewing during a renewal |
| Recovering | Rebuilding the transport with the session the helper holds | Connecting, or Renewing during a renewal |
| Closing session | Stopping the transport, removing routes and DNS and logging out, before a requested renewal or an account change | Connecting, or Renewing during a renewal |
| Signing in | The worker runs. Its steps are started, SMS requested, awaiting code, awaiting consent, finishing | Connecting or Renewing, or Action required when a code or consent is needed |
| Starting tunnel | The helper starts OpenConnect with the new session | Connecting, or Renewing during a renewal |
| Verifying | The tunnel is configured, and KAIST has not answered through it yet | Connecting, or Renewing during a renewal |
| Connected | KAIST answered through the tunnel | Connected |
| Waiting | An automatic retry is due at a known time, or an event such as the network returning ends the wait | Waiting, or Action required when the cause needs the person |
| Paused | A sign-in failed after its SMS request, so automatic sign-in waits for **Request New Code** | Action required |
| Needs Keychain permission | A sign-in or renewal needs the password, and a silent read was refused | Action required |
| Blocked | Only the person can fix the cause, or the fix is observed from outside, such as a reinstall | Action required, or Waiting when the cause clears by itself |
| Asleep | The Mac sleeps, and nothing runs | Waiting |

Data lives only in the state that uses it: a sign-in's deadline only inside Signing in, a retry time only inside Waiting or Recovering, so leaving a state drops them. Beside the connection, the machine keeps facts that every event may update in any state: the helper's last status, its protocol compatibility and how many polls in a row went unanswered, and whether the Mac is awake and online.

Two values outlive phases inside Requested. The *renewal record* follows one renewal until its new tunnel answers KAIST, through pauses, sleep and recovery, so one Activity row describes it. The *credential* says whether the password is in memory, not read yet, or unavailable.

```mermaid
stateDiagram-v2
  [*] --> Observing: Connect or launch
  Observing --> CheckingPath: no usable transport
  Observing --> Recovering: helper holds a session
  CheckingPath --> SigningIn: path works, password in memory
  CheckingPath --> Waiting: a link is broken
  SigningIn --> StartingTunnel: session received
  SigningIn --> Paused: failure after the SMS request
  StartingTunnel --> Verifying: tunnel configured
  Recovering --> Verifying: tunnel configured
  Verifying --> Connected: KAIST answers
  Connected --> Recovering: network change, or KAIST silent twice
  Connected --> SigningIn: KAIST ended the session at expiry
  Waiting --> CheckingPath: retry time or network returns
  Paused --> CheckingPath: Request New Code
```

The diagram shows the main paths only. Reading password, Closing session, Needs Keychain permission, Blocked and Asleep sit beside them, and Disconnect leaves every phase for Disconnecting.

### Events and effects

Events come from four sources:

- **The person and the command**: Connect, Disconnect, Retry Now, Renew Session, Replace Other Session, a typed code, Save in Account settings, Allow Keychain Access, Compare Routes, and a refresh when the panel opens.
- **Results of effects**: a helper reply, a worker message or its end, a path report, a KAIST probe result, a route comparison, a password read.
- **macOS**: a network change, sleep and wake.
- **The clock**: one tick when the machine's next deadline arrives.

Effects ask the outside world to act: send a helper request, start, feed or cancel the worker, read or forget the password, check the path, probe KAIST, compare routes, add a statistics sample, or change an Activity row.

### Stale replies

Each piece of asynchronous work gets a `WorkID` when it starts, and its result carries that ID back. The state holds the IDs it waits for. A reply whose ID the state does not hold changes nothing. IDs are typed by kind of work, so a probe's ID cannot answer a path check, and they are never reused in one run of the app. This is how a late sign-in result after Disconnect, or a path report from before a network change, is ignored.

### One timer

Time is data in the state: a retry time, a sign-in deadline, the next KAIST probe, the next helper poll. `Machine.nextDeadline` is the earliest of them. The runner keeps one timer at that time and sends a clock event when it fires. The timer runs in the common run-loop modes, so menu tracking and modal dialogs do not pause connection management.

### The runner

`Controller` owns no decisions. It writes the saved Connect or Disconnect choice before telling the machine, then feeds events one at a time, executes the returned effects in order, and turns each result back into an event. It holds the KAIST password in memory, because the machine must never contain a secret. It also observes macOS: network changes are coalesced into one event per real change, because a dock produces bursts of path updates.

The status panel, the menu bar icon, Settings, notifications and `auto-kvpn status` read the machine through one value, `Display` in `ConnectionDisplay`, a pure function of the machine and the time. It holds the shown state, the sentence, the problem with its fix, the code or consent deadline, and the set of controls that can act now. A control is enabled only when `Display.actions` holds it, and each action carries what the person saw: the session to renew, the sign-in to continue, the code prompt to answer. A click is carried out only while the current display still holds the same action, so a background change cannot turn it into something else. Progress during a renewal is shown as Renewing. Nothing displayed is stored separately, so the display cannot disagree with the state.

### Readiness

What the app needs from the Mac and the iPhone is one value, `Readiness` in [`Readiness.swift`](../macos/App/Readiness.swift). Setup shows its six items and the panel its summary line, so the two cannot disagree. It is derived from the machine's helper link and credential, kept current by the machine's own status poll, and one check round: a silent Keychain check, one `kvpn_sms.py --check`, which reports the newest KVPN text's time and never its words, and one read of the notification settings. With **Automatic SMS** off the round skips Messages and the worker accepts only a typed code. `Machine.requestedText` records whether the text of the last automatic code wait arrived.

## Presence and the status view

Where the app appears is one preference, `AppPresence` in [`AppPresence.swift`](../macos/App/AppPresence.swift): **Menu Bar**, **Dock and Window** or **Both**. Its decisions are pure functions of the choice: the activation policy (an accessory app without a Dock icon, or a regular app), whether the menu bar shield shows, and whether changing the choice opens or closes the status window. `PresenceApplier` applies them to AppKit and draws the state into the menu bar shield and the Dock icon. The bundle starts as an accessory (`LSUIElement`), so the menu bar choice never shows a Dock icon, and the applier turns the app regular at launch for the other two.

The panel and the window are two hosts of one SwiftUI view, `StatusView` in [`StatusPresenter.swift`](../macos/App/StatusPresenter.swift), with one model. `StatusPresenter` reads one `StatusSnapshot` for both, carries out the clicks of both through the same check of what the person saw, and runs the statistics refresh only while one of them is visible. The panel has a fixed width and its content's height within the screen. The window opens at its content's height, can be made wider up to 800 points, not taller, keeps its frame as `StatusWindow`, and is hidden, not released, when closed, so closing it ends nothing. The Dock menu is `DockMenuItem`, enabled from `Display.actions` and acting through the same check. A terminate request asks first only while the app is in the Dock and the request is neither Quit and Disconnect nor macOS's own at logout, restart or shutdown, which carries a quit reason. Without a Dock icon a terminate request comes from macOS, such as System Settings' Quit & Reopen, and launchd starts the app again.

Every color the app draws is a role of `Palette` in [`Palette.swift`](../macos/App/Palette.swift), such as `connected`, `attention` or `outline`, which resolves for the appearance it is drawn in from a light and dark pair or a system color. Views use only these roles and the system's `.primary` and `.secondary` styles, which `scripts/check-colors.py` enforces, and `tests/PaletteTests.swift` checks each role's contrast in both appearances. The **Appearance** preference, `AppearanceChoice` in `DisplayPreferences`, is applied in one place, the app delegate, which sets the app's appearance and the panel's. The menu bar shield is drawn with the same roles but resolved for the menu bar's own appearance, and the Dock badge always in the light one.

Every button's size and style is a role in [`Controls.swift`](../macos/App/Controls.swift): `action` for a place's main actions and the links in a heading or a footer at the regular size, and `inlineAction` for a side action in a row of text at the small size. Each role also resets the font, so a button's title never takes the font of the text around it. Views set no control size, button style or button font of their own, which `scripts/check-controls.py` enforces.

Every text's font is a role of `TextRole` in [`Typography.swift`](../macos/App/Typography.swift), such as `sectionHeading`, `sentence` or `note`, each built on a system text style with its weight and digit style fixed, and views give it with `.textRole(_:)`, which `scripts/check-text.py` enforces.

Windows and the panel take their content's size: Settings the chosen tab's (`SettingsLayout`), the panel and the status window the content's height, with their top edges in place. Every scrolling area is a `ScrollArea` in [`Scrolling.swift`](../macos/App/Scrolling.swift), whose content stays clear of the scroller. Only unbounded lists and content taller than the screen (`ScreenRoom`) scroll, and `scripts/check-scrolling.py` fails on a scroll view elsewhere. [`Structure.swift`](../macos/App/Structure.swift) owns slots that keep their size (STA-18), feedback's lifetime and framed lists, and [`HandOff.swift`](../macos/App/HandOff.swift) the return from a macOS dialog (STA-19).

A copy opened from Finder or Spotlight hands over to the login item, so the started app cannot tell that launch from a login by itself. The copy leaves an empty directory, `open-requested`, in the app's support folder, and the started app removes it as it reads it (`OpenRequest`). After the first check round, the window opens for that launch, and for any other launch only when the display shows Action required or `Readiness` has a problem.

## Sign-in

The sign-in worker follows KAIST's web sign-in in [`kvpn_gateway.py`](../signin/kvpn_gateway.py) and reports each step to the app. It announces the SMS request before making it, because the text may arrive even if the reply is lost. From that moment every failure pauses automatic sign-in instead of retrying, so that one problem cannot send many texts, and no control may start another sign-in. It then sends KAIST's redacted reply (`CodeRequestReply`) in `code-requested`, which the app saves with the sign-in's Activity row. A reply that refuses unambiguously ends the sign-in with the error kind `code-refused`.

The code comes from Messages when the app has Full Disk Access: [`kvpn_sms.py`](../signin/kvpn_sms.py) reads the Messages database read-only every two seconds and takes the newest code from the KVPN sender that arrived after the request. Without access, when the sender is not known, or with **Automatic SMS** off, the app asks the person to type it. A typed code is accepted during the whole wait, also while Messages is read: the worker takes whichever code comes first and announces a code it read with `code-read`, so the app sends no typed code after it. When no text has reached the Mac 20 s after the request (`SignIn.textExpected`), the machine marks the wait late on its one timer, and the panel asks for the code from the iPhone. Automatic reading and typing share one deadline, the end of the whole attempt, five minutes after it started.

When KAIST reports another active session, the worker stops inside its verified exchange and asks for consent. **Replace Other Session** sends an explicit confirmation through the worker's input and the same sign-in continues without a second SMS. Consent is never given at worker start, saved, or inferred.

Apart from that reply, the worker reports only codes: an error kind and reason, an HTTP status, a Python exception type, or why Messages could not be read (`permission`, `no-messages`, `no-sender`, `database`). The app turns them into a [`Problem`](#problems).

## Recovery and renewal

- **Path check.** Before a sign-in or resume, [`PathCheck.swift`](../macos/App/PathCheck.swift) checks the links Network › Internet › KVPN server in order, bound to the physical interface, and reports the first broken one. No SMS is requested before the server answers. Apple's captive check is supporting evidence only and cannot block a reachable server.
- **Resume first.** After wake or a network change, the helper's held session is resumed before any new sign-in is considered, so a move costs no SMS while KAIST accepts the session.
- **Retries and the KAIST probe** follow the [failure and recovery model](recovery.md#retries-and-the-kaist-check), with the delays in [`Recovery.swift`](../macos/Shared/Recovery.swift).
- **Renewal at expiry.** A working session is never ended early. Past the session's expiry, the app waits until KAIST ends the session and the transport closes, then signs in again without a logout, because the session is already gone. The helper refuses to restart an expired session, so a tunnel that stops answering after expiry also leads to a sign-in.
- **Requested renewal.** **Renew Session…** acts only on the session the person saw. It reads the password first and keeps the tunnel if that fails, then stops the transport, removes routes and DNS, logs out and signs in.
- **Counting.** A renewal or recovery counts once its new tunnel answers KAIST, with whether it needed the person, the same in History, Activity and `status --json`.

## Problems

Everything that stops, interrupts or holds a requested connection is one case of the closed enum `Problem` in [`Problem.swift`](../macos/App/Problem.swift). A new cause is a new case, and the compiler then lists every derivation to complete. From each case the app derives:

- the **link** of the path it breaks: Network, Internet, KVPN server, Sign-in, Tunnel or KAIST.
- the one **sentence** the person reads, and the one **fix** the panel offers, such as *Open Network Settings…* or *Replace Other Session*.
- whether it **needs the person** (Action required) or Auto KVPN keeps trying (Waiting).
- how long to wait before a **notification**.
- the **Activity cause** and **renewal issue** names it is saved under. These names are a stored format, so they stay stable when cases change.

| Link | Example cases |
| --- | --- |
| Network | no network, no address, asleep |
| Internet | captive portal, no DNS server, DNS not answering, internet unreachable |
| KVPN server | server unreachable, server not confirmed |
| Sign-in | no account, Keychain problem, unreadable settings, choice not saved, a sign-in failure (code needed, consent needed, account rejected, code timed out, page changed, and others), session expired before start |
| Tunnel | helper unanswered, helper incompatible, helper refused, a network failure reported by the helper |
| KAIST | KAIST silent through the tunnel |

An unknown cause stays unknown: an unclassified reply becomes an unexpected-error case with Retry, never a guessed fix.

## Secrets and privilege

| Secret | Where it lives | Never |
| --- | --- | --- |
| KAIST password | The login Keychain, and the app's memory while a connection is requested | In the machine, arguments, logs, Activity or status |
| Session cookie | The worker until it returns, the helper's memory, OpenConnect's standard input | In arguments, logs or status. On disk only in the hand-over file during an upgrade |
| SMS code | The worker, and the code event in the app, whose description is redacted | Saved anywhere |
| Mac administrator password | macOS's own prompt during install, repair and removal | Seen by the app |

The app reads Keychain with file-based Keychain interaction turned off, so a background read never opens a dialog. Only **Save** and **Allow Keychain Access** may. A failed read is not a wrong password and never deletes the item. The app is signed locally without an Apple Team ID, so macOS appears to tie Keychain trust to each build, and a reinstall can lose silent access. The app therefore reads the password as soon as it adopts a session after an upgrade, and asks while the tunnel still works.

The helper's privilege is narrow. It accepts the fixed requests of the [helper protocol](helper.md#the-helper-protocol) from the installing user's ID only, and the network hook only from a root peer that is its own OpenConnect process. The destination is fixed to `kvpn.kaist.ac.kr`. OpenConnect and its whole library chain are copied into the root-owned `/Library/PrivilegedHelperTools/local.auto-kvpn`, and it runs under the fixed sandbox profile [`Transport.sb`](../macos/Helper/Transport.sb). The profile blocks Homebrew and user configuration, limits executable mappings to the installed runtime and macOS, and limits subprocesses to the network hook started through `/bin/sh` and the system shells it hands to. TLS trusts a root-owned snapshot of the macOS system roots taken at build time.

The transport log keeps OpenConnect's messages and the helper's network steps with the cookie, credentials, e-mail addresses, phone numbers and long digit runs removed ([`TransportLog.swift`](../macos/Helper/TransportLog.swift)).

This is a single-user trust model. Any program running as the installing user can request connection changes through the command. It does not defend against a compromised user account or administrator. The sandbox uses Apple's deprecated `sandbox-exec`, because a local installation has no Developer ID provisioning. The build fails if the profile cannot load the runtime.

## Data on disk

| Location | Owner | Holds |
| --- | --- | --- |
| `~/Library/Application Support/auto-kvpn/preferences.json` | App | Account name, realm, the saved Connect choice, the **Automatic SMS** setting and its format version, 2.1. Formats 1 and 2.0 are read. Another major version is refused by name, and unknown or damaged files are kept and reported, never overwritten. |
| `~/Library/Application Support/auto-kvpn/activity.sqlite3` | App | Saved Activity: problems and renewals with their stages, outcomes and KAIST's redacted reply to the code request, for 30 days or 1,000 entries, unresolved entries kept first. One writer on a background queue. A storage error leaves the connection working. |
| `~/Library/Preferences/local.auto-kvpn.app.plist` | App | Where the app is shown, the icon style, the statistics refresh interval and the status window's frame |
| Login Keychain | App | The KAIST password |
| `/var/run/auto-kvpn-helper/routes.json` | Helper | The route journal. Under `/var/run`, so a restart of the Mac clears it with the routes. |
| `/var/run/auto-kvpn-helper/session.json` | Helper | The session during an upgrade only |
| `/Library/Logs/auto-kvpn/transport.log` | Helper | The redacted transport log, at most two files of 1 MiB |

Live history, probe samples and recent diagnostic messages are held in memory with fixed caps and reset with the app. History's ticks come from each transition ([`HistoryMarks.swift`](../macos/App/HistoryMarks.swift)).

## Timing

| Constant | Value | Reason |
| --- | --- | --- |
| Helper status poll | 10 s while awake | Notices a stopped transport soon, at little cost |
| Helper counted as unanswered | 3 polls in a row (30 s) | A loaded Mac can delay one reply |
| KAIST probe | every 60 s, one recheck after 10 s | A dead tunnel is noticed within about seventy seconds, and one lost reply changes nothing |
| KAIST probe budget | 5 s for all DNS servers, each question sent up to three times | One UDP datagram can be lost |
| Retry delays | 2, 5, 10, 20, then 30 s | Fast first retries, and a cap so a down server is retried twice a minute |
| Sign-in attempt | 300 s | Long enough to notice a notification and type a code, short enough that a stuck sign-in cannot hold a renewal. The code deadline is the same. |
| Notification delay | at once when only the person can act, 60 s for a local network problem, 180 s for an unreachable KVPN server, 300 s for an outage without a known cause while online | A dock or Wi-Fi often settles within a minute, and a server's maintenance can last minutes |
| Route comparison | The first server's share of the 5 s probe budget, per path | As the routine check asks, and bounded |
| Transport stop | SIGKILL after 8 s | OpenConnect must not hold the helper |
| Route cleanup pass | starts deletions for at most 8 s | The helper's lock and launchd's ten-second exit limit are not held up. Routes not reached stay in the journal. |
| Logout request | 15 s | Its own limit, separate from the transport's stop |
| Socket replies | 10 s, 60 s for the network hook | A hook may be installing many routes |
| Hand-over file | at most 10 minutes old | The installer starts the new helper within seconds |
| History and samples | 24 hours, at most 1,440 samples, 4,096 intervals and 4,096 event ticks | A day of one-minute samples, bounded memory |
