# 6. Runtime View

How the building blocks act together: the states the connection machine holds and the controls each offers, how the machine runs, and the sign-in, recovery, renewal and upgrade sequences.

## The connection's states and controls

### Regions and phases

The machine holds the connection in exactly one of three regions:

- **Off**: no connection is requested, and the helper has confirmed that no transport or session remains, that routes and DNS are removed and that the logout finished.
- **Disconnecting**: no connection is requested, and the helper has not confirmed all of that yet. The status is headed **Disconnecting…**.
- **Requested**: a connection is requested and saved. A *phase* says what happens now.

| Phase | What happens | Shown as |
| --- | --- | --- |
| Observing | Waiting for one helper status before deciding, after launch, Connect, wake, or a helper that answers again | Connecting, or Renewing during a renewal |
| Checking path | Checking network, internet and the KVPN server before a sign-in or resume | Connecting, or Renewing during a renewal |
| Reading password | Reading the password from Keychain without a dialog | Connecting, or Renewing during a renewal |
| Recovering | Rebuilding the transport with the session the helper holds | Connecting, or Renewing during a renewal |
| Closing session | Stopping the transport, removing routes and DNS and logging out, before a requested renewal or an account change | Connecting, or Renewing during a renewal |
| Signing in | The worker runs. Its steps are started, SMS requested, awaiting code, awaiting consent, finishing | Connecting or Renewing, Waiting for the SMS code when the text is late, or Action required when only a typed code or a consent helps |
| Starting tunnel | The helper starts OpenConnect with the new session | Connecting, or Renewing during a renewal |
| Verifying | The tunnel is configured, and KAIST has not answered through it yet | Connecting, or Renewing during a renewal |
| Connected | KAIST answered through the tunnel | Connected |
| Waiting | An automatic retry is due at a known time, or an event such as the network returning ends the wait | Waiting, or what it waits for, such as Waiting for network sign-in, when the person can help |
| Paused | A sign-in failed after its SMS request, so automatic sign-in waits for **Request New Code** | Action required |
| Needs Keychain permission | A sign-in or renewal needs the password, and a silent read was refused | Action required |
| Blocked | Only the person can fix the cause, or the fix is observed from outside, such as a reinstall | Action required or Reinstall needed, or Helper stopped while the helper may answer again |
| Asleep | The Mac sleeps, and nothing runs | Waiting |

### Who moves a state forward

Every state is of one kind, `Mover` in [`ConnectionDisplay.swift`](../../macos/App/ConnectionDisplay.swift), and `Machine.mover` is the one place that decides it. The headline, its color, the shield, the history's color, the notification's title and `status --json`'s `mover` field read it.

| Kind | Meaning | Headlines | Color | History |
| --- | --- | --- | --- | --- |
| Settled | Connected, or Off with nothing to fix | Connected, Off | Green, grey | Connected, Off or asleep |
| Auto KVPN alone | It moves on by itself. The person can at most hurry it, with **Retry Now** or a typed code | Connecting, Renewing, Waiting, Disconnecting… | Grey | Recovering |
| Auto KVPN or the person | It may move on by itself, and the person can help or may have to | What it awaits: Waiting for the SMS code, Helper stopped, Waiting for the helper, Waiting for network sign-in, Waiting for network settings, Waiting for DNS | Amber | Recovering, because it may end without the person |
| Only the person | Nothing moves without the person | Action required, Reinstall needed | Red | Awaiting your action |

A pause and a refused Keychain read are only the person whatever their problem, so no text is sent without a click. A failure that only the person fixes, waiting after **Retry Now** sent its stop, is Auto KVPN alone, because the helper's answer moves it on. [`ReachableStatesTests`](../../tests/ReachableStatesTests.swift) checks each reachable state's kind against the causes that leave it. *Progress* there is a move to a higher rank along the way to Connected, or from Disconnecting to Off, by a cause that is not the person's and that the real worker or helper can send in that state. Only the person has no such cause. The other two have progress, or a pending step of their own work that moves them.

Two values outlive phases inside Requested. The *renewal record* follows one renewal until its new tunnel answers KAIST, through pauses, sleep and recovery, so one Activity row describes it. The *credential* says whether the password is in memory, not read yet, or unavailable.

### Controls

What the person sees is one value, `Display` in [`ConnectionDisplay.swift`](../../macos/App/ConnectionDisplay.swift), a pure function of the machine and the time. It holds the headline, the shown state, the sentence, the problem with its fix, a warning such as the renewal that needs Keychain access, the code or consent deadline, and the set of controls that can act now, `Display.actions`. A control is enabled only when that set holds it, and each action carries what the person saw: the session to renew, the sign-in to continue, the code prompt to answer. A click is carried out only while the current display still holds the same action, so a background change cannot turn it into something else. The panel, the window, the Dock menu, Setup's footer and `auto-kvpn status` all read this one value.

Each control is named by what the click does, decided in one place:

- **The end control**, `EndControl`, ends the request. Every one sends Disconnect, as `auto-kvpn disconnect` does, and its name says what ending costs: **Disconnect** while the helper holds a session or may, as after launch before its first status, **Cancel Sign-in** while an SMS code is requested and the sign-in has not finished, **Keep Other Session** while KAIST asks to replace another session, and **Stop Trying** while nothing is held or requested. Closing a session for a renewal is **Stop Trying**, because the helper is already logging out.
- **Retry Now** is named **Request New Code** in a pause with no session held, because it starts a sign-in that requests an SMS code, which invalidates the earlier one. After a refused or expired consent it is **Sign In Again**.
- **Connect** is offered while nothing is requested, in Off and while disconnecting, when the helper and the password are ready, by `Display.offersConnect`.
- While disconnecting, **Disconnect** is offered again only when that choice could not be saved, and **Retry Now** only when the helper did not finish the stop, which it sends again.

No sentence names a control that its state does not offer. A paused sign-in's sentence names no retry control, because the control's name says what it does.

### State diagram

Two diagrams show the same headlines and what moves between them. The first holds what the person can do, each control by its name, with the end controls each headline offers. The second holds what happens by itself, each cause by where it comes from: the helper, the network, the path check, the sign-in worker, KAIST's check through the tunnel, sleep, wake and timers. Both are generated from every state the connection reaches, so they cannot differ from the code.

<!-- Generated from the reachable states by tests/ReachableStatesTests.swift. Regenerate with ./scripts/generate-state-diagram.sh, never by hand. -->

**What you can do.** Each arrow is a control. The note beside a headline names the end controls it offers.

```mermaid
stateDiagram-v2
  state "Disconnecting…" as Disconnecting
  state "Waiting for … (you can help)" as WaitingFor
  state "Action required, Reinstall needed" as ActionRequired
  Off --> Disconnecting: end control
  Off --> Connecting: Connect
  Off --> ActionRequired: Connect, end control
  Disconnecting --> Connecting: Connect
  Disconnecting --> ActionRequired: Connect, end control
  Connecting --> Disconnecting: end control
  Connecting --> WaitingFor: end control
  Connecting --> ActionRequired: end control
  Renewing --> Disconnecting: end control
  Renewing --> ActionRequired: end control
  Waiting --> Disconnecting: end control
  Waiting --> Connecting: Connect, Retry Now
  Waiting --> Renewing: Connect, Retry Now
  Waiting --> WaitingFor: end control
  Waiting --> ActionRequired: Connect, end control
  WaitingFor --> Disconnecting: Retry Now, end control
  WaitingFor --> Connecting: Connect, Enter Verification Code…, Retry Now, Send Code by Email
  WaitingFor --> Renewing: Enter Verification Code…, Retry Now, Send Code by Email
  WaitingFor --> ActionRequired: Connect, end control
  ActionRequired --> Disconnecting: Retry Now, end control
  ActionRequired --> Connecting: Allow Keychain Access…, Connect, Enter Verification Code…, Replace Other Session, Request New Code, Retry Now, Save in Account, Send Code by Email, Sign In Again
  ActionRequired --> Renewing: Allow Keychain Access…, Connect, Enter Verification Code…, Replace Other Session, Request New Code, Retry Now, Save in Account, Send Code by Email, Sign In Again
  ActionRequired --> Waiting: Connect, Retry Now
  ActionRequired --> WaitingFor: end control
  Connected --> Disconnecting: end control
  Connected --> Renewing: Allow Keychain Access…, Renew Session…, Save in Account
  Connected --> ActionRequired: end control
  note right of Off: no end control
  note right of Disconnecting: no end control
  note right of Connecting: end control: Disconnect, Cancel Sign-in, Stop Trying
  note right of Renewing: end control: Disconnect, Cancel Sign-in, Stop Trying
  note right of Waiting: end control: Disconnect, Stop Trying
  note right of WaitingFor: end control: Disconnect, Cancel Sign-in, Stop Trying
  note right of ActionRequired: end control: Disconnect, Cancel Sign-in, Keep Other Session, Stop Trying
  note right of Connected: end control: Disconnect
```

**What happens by itself.** Each arrow is something Auto KVPN, the helper, KAIST or the Mac does.

```mermaid
stateDiagram-v2
  state "Disconnecting…" as Disconnecting
  state "Waiting for … (you can help)" as WaitingFor
  state "Action required, Reinstall needed" as ActionRequired
  [*] --> Connecting: launch with Connect saved
  [*] --> Disconnecting: launch with Disconnect saved
  Off --> Disconnecting: helper
  Off --> Waiting: helper
  Off --> ActionRequired: helper
  Disconnecting --> Off: helper
  Disconnecting --> Waiting: helper
  Disconnecting --> WaitingFor: helper
  Disconnecting --> ActionRequired: helper
  Connecting --> Renewing: helper
  Connecting --> Waiting: helper, network change, path check, sign-in worker, sleep
  Connecting --> WaitingFor: helper, path check, timer
  Connecting --> ActionRequired: helper, network change, path check, sign-in worker, timer
  Connecting --> Connected: KAIST check
  Renewing --> Waiting: helper, network change, path check, sign-in worker, sleep
  Renewing --> WaitingFor: path check, timer
  Renewing --> ActionRequired: helper, network change, path check, sign-in worker, timer
  Renewing --> Connected: KAIST check
  Waiting --> Off: helper
  Waiting --> Disconnecting: helper
  Waiting --> Connecting: helper, network change, path check, wake
  Waiting --> Renewing: helper, network change, path check, wake
  Waiting --> WaitingFor: helper, path check
  Waiting --> ActionRequired: helper, path check, wake
  WaitingFor --> Off: helper
  WaitingFor --> Disconnecting: helper
  WaitingFor --> Connecting: helper, network change, path check, sign-in worker
  WaitingFor --> Renewing: helper, network change, path check, sign-in worker
  WaitingFor --> Waiting: helper, network change, path check, sleep
  WaitingFor --> ActionRequired: helper, network change, path check, sign-in worker, timer
  ActionRequired --> Off: helper
  ActionRequired --> Disconnecting: helper
  ActionRequired --> Connecting: helper, sign-in worker
  ActionRequired --> Renewing: helper, sign-in worker
  ActionRequired --> Waiting: helper, sleep
  ActionRequired --> WaitingFor: helper
  Connected --> Connecting: KAIST check, helper, network change
  Connected --> Renewing: KAIST check, helper, network change
  Connected --> Waiting: helper, network change, sleep
  Connected --> ActionRequired: helper
```

<!-- End of the generated diagram. -->

## Running the machine

### Stale replies

Each piece of asynchronous work gets a `WorkID` when it starts, and its result carries that ID back. The state holds the IDs it waits for. A reply whose ID the state does not hold changes nothing. IDs are typed by kind of work, so a probe's ID cannot answer a path check, and they are never reused in one run of the app. This is how a late sign-in result after Disconnect, or a path report from before a network change, is ignored.

### One timer

Time is data in the state: a retry time, a sign-in deadline, the next KAIST probe, the next helper poll. `Machine.nextDeadline` is the earliest of them. The runner keeps one timer at that time and sends a clock event when it fires. The timer runs in the common run-loop modes, so menu tracking and modal dialogs do not pause connection management.

### The runner

`Controller` owns no decisions. It writes the saved Connect or Disconnect choice before telling the machine, then feeds events one at a time, executes the returned effects in order, and turns each result back into an event. It holds the KAIST password in memory, because the machine must never contain a secret. It also observes macOS: network changes are coalesced into one event per real change, because a dock produces bursts of path updates.

The status panel, the menu bar icon, Settings, notifications and `auto-kvpn status` read the machine through one value, `Display` in `ConnectionDisplay`, a pure function of the machine and the time, which [the connection's states and controls](#controls) describes. Nothing displayed is stored separately, so the display cannot disagree with the state.

## Sign-in

The sign-in worker follows KAIST's web sign-in in [`kvpn_gateway.py`](../../signin/kvpn_gateway.py) and reports each step to the app. It announces the SMS request before making it, because the text may arrive even if the reply is lost. From that moment every failure pauses automatic sign-in instead of retrying, so that one problem cannot send many texts, and no control may start another sign-in. It then sends KAIST's redacted reply (`CodeRequestReply`) in `code-requested`, which the app saves with the sign-in's Activity row. A reply that refuses unambiguously ends the sign-in with the error kind `code-refused`.

The code comes from Messages when the app has Full Disk Access: [`kvpn_sms.py`](../../signin/kvpn_sms.py) reads the Messages database read-only every two seconds and takes the newest code from the KVPN sender that arrived after the request. Without access, when the sender is not known, or with a typed delivery (`CodeDelivery`), the app asks the person to type it. With the email delivery the worker asks KAIST for an email instead of a text and never opens Messages. **Send Code by Email** ends a sign-in whose text did not come and starts one with the email delivery, once (`Machine.offersEmailCode`, `Requested.emailOnce`). A typed code is accepted during the whole wait, also while Messages is read: the worker takes whichever code comes first and announces a code it read with `code-read`, so the app sends no typed code after it. When no text has reached the Mac 20 s after the request (`SignIn.textExpected`), the machine marks the wait late on its one timer, and the panel asks for the code from the iPhone. Automatic reading and typing share one deadline, the end of the whole attempt, five minutes after it started.

When KAIST reports another active session, the worker stops inside its verified exchange and asks for consent. **Replace Other Session** sends an explicit confirmation through the worker's input and the same sign-in continues without a second SMS. The worker answers the form KAIST showed: it posts the hidden fields, the continue button and the first listed session to the form's own address, which must be the gateway's. A page without such a form stops the sign-in with `confirmation-form` before consent is asked. Consent is never given at worker start, saved, or inferred.

Apart from that reply and the types and names of that form's fields, the worker reports only codes: an error kind and reason, an HTTP status, a Python exception type, or why Messages could not be read (`permission`, `no-messages`, `no-sender`, `database`). The app turns them into a [`Problem`](08-cross-cutting-concepts.md#problems).

## Recovery and renewal

- **Path check.** Before a sign-in or resume, [`PathCheck.swift`](../../macos/App/PathCheck.swift) checks the links Network › Internet › KVPN server in order, bound to the physical interface, and reports the first broken one. It connects in both address families, the network's own first ([A network without its own IPv4 is checked over IPv6](quality-scenarios/recovery.md#a-network-without-its-own-ipv4-is-checked-over-ipv6)). No SMS is requested before the server answers. Apple's captive check is supporting evidence only and cannot block a reachable server.
- **Resume first.** After wake or a network change, the helper's held session is resumed before any new sign-in is considered, so a move costs no SMS while KAIST accepts the session.
- **Retries and the KAIST probe** follow the [failure and recovery model](../user/recovery.md#retries-and-the-kaist-check), with the delays in [`Recovery.swift`](../../macos/Shared/Recovery.swift).
- **Renewal at expiry.** A working session is never ended early. Past the session's expiry, the app waits until KAIST ends the session and the transport closes, then signs in again without a logout, because the session is already gone. The helper refuses to restart an expired session, so a tunnel that stops answering after expiry also leads to a sign-in.
- **Requested renewal.** **Renew Session…** acts only on the session the person saw. It reads the password first and keeps the tunnel if that fails, then stops the transport, removes routes and DNS, logs out and signs in.
- **Counting.** A renewal or recovery counts once its new tunnel answers KAIST, with whether it needed the person, the same in History, Activity and `status --json`.

## Upgrades keep the session

Before the installer stops the installed helper, it asks that helper to hand over. The helper writes the session cookie and its times to `/var/run/auto-kvpn-helper/session.json`, readable by root only, and closes OpenConnect without a logout. The new helper reads and deletes the file at start. It ignores a file that is not a private root-owned regular file, that was written before the Mac last started or more than ten minutes ago, or whose session has expired or claims more than ten hours ([`SessionHandoff.swift`](../../macos/Helper/SessionHandoff.swift)). The restarted app then finds a held session and resumes it. Disconnect, removal and a restart of the Mac do not hand over, so they log out.
