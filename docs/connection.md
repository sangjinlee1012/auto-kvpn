# The connection's states and controls

This page explains, for a developer, the states the connection machine holds, what each shows and which controls it offers. [Architecture](architecture.md#the-connection-machine) explains how the machine decides and runs, and the [requirements](requirements/status.md) say what the person must see.

## Regions and phases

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
| Signing in | The worker runs. Its steps are started, SMS requested, awaiting code, awaiting consent, finishing | Connecting or Renewing, or Action required when a code or consent is needed |
| Starting tunnel | The helper starts OpenConnect with the new session | Connecting, or Renewing during a renewal |
| Verifying | The tunnel is configured, and KAIST has not answered through it yet | Connecting, or Renewing during a renewal |
| Connected | KAIST answered through the tunnel | Connected |
| Waiting | An automatic retry is due at a known time, or an event such as the network returning ends the wait | Waiting, or Action required when the cause needs the person |
| Paused | A sign-in failed after its SMS request, so automatic sign-in waits for **Request New Code** | Action required |
| Needs Keychain permission | A sign-in or renewal needs the password, and a silent read was refused | Action required |
| Blocked | Only the person can fix the cause, or the fix is observed from outside, such as a reinstall | Action required, or Waiting when the cause clears by itself |
| Asleep | The Mac sleeps, and nothing runs | Waiting |

Two values outlive phases inside Requested. The *renewal record* follows one renewal until its new tunnel answers KAIST, through pauses, sleep and recovery, so one Activity row describes it. The *credential* says whether the password is in memory, not read yet, or unavailable.

## Controls

What the person sees is one value, `Display` in [`ConnectionDisplay.swift`](../macos/App/ConnectionDisplay.swift), a pure function of the machine and the time. It holds the headline, the shown state, the sentence, the problem with its fix, a warning such as the renewal that needs Keychain access, the code or consent deadline, and the set of controls that can act now, `Display.actions`. A control is enabled only when that set holds it, and each action carries what the person saw: the session to renew, the sign-in to continue, the code prompt to answer. A click is carried out only while the current display still holds the same action, so a background change cannot turn it into something else. The panel, the window, the Dock menu, Setup's footer and `auto-kvpn status` all read this one value.

Each control is named by what the click does, decided in one place:

- **The end control**, `EndControl`, ends the request. Every one sends Disconnect, as `auto-kvpn disconnect` does, and its name says what ending costs: **Disconnect** while the helper holds a session or may, as after launch before its first status, **Cancel Sign-in** while an SMS code is requested and the sign-in has not finished, **Keep Other Session** while KAIST asks to replace another session, and **Stop Trying** while nothing is held or requested. Closing a session for a renewal is **Stop Trying**, because the helper is already logging out.
- **Retry Now** is named **Request New Code** in a pause with no session held, because it starts a sign-in that requests an SMS code, which invalidates the earlier one. After a refused or expired consent it is **Sign In Again**.
- **Connect** is offered while nothing is requested, in Off and while disconnecting, when the helper and the password are ready, by `Display.offersConnect`.
- While disconnecting, **Disconnect** is offered again only when that choice could not be saved, and **Retry Now** only when the helper did not finish the stop, which it sends again.

No sentence names a control that its state does not offer. A paused sign-in's sentence names no retry control, because the control's name says what it does.

## State diagram

The diagram shows the headlines the status shows and what moves between them: the person's controls by their names, and the other causes by where they come from: the helper, the sign-in worker, the path check, the KAIST check, a network change, sleep, wake and the timer. Each note names the end controls a headline can offer. The tests generate it from every state the machine reaches ([Reachable states](development.md#tests)), and `./scripts/test.sh` fails while the committed diagram differs.

<!-- Generated from the reachable states by tests/ReachableStatesTests.swift. Regenerate with ./scripts/generate-state-diagram.sh, never by hand. -->

```mermaid
stateDiagram-v2
  state "Disconnecting…" as Disconnecting
  state "Action required" as ActionRequired
  [*] --> Connecting: launch with Connect saved
  [*] --> Disconnecting: launch with Disconnect saved
  Off --> Disconnecting: end control, helper
  Off --> Connecting: Connect
  Off --> Waiting: helper
  Off --> ActionRequired: Connect, end control, helper
  Disconnecting --> Off: helper
  Disconnecting --> Connecting: Connect
  Disconnecting --> Waiting: helper
  Disconnecting --> ActionRequired: Connect, end control, helper
  Connecting --> Disconnecting: end control
  Connecting --> Renewing: helper
  Connecting --> Waiting: helper, network change, path check, sign-in worker, sleep
  Connecting --> ActionRequired: end control, helper, network change, path check, sign-in worker, timer
  Connecting --> Connected: KAIST check
  Renewing --> Disconnecting: end control
  Renewing --> Waiting: helper, network change, path check, sign-in worker, sleep
  Renewing --> ActionRequired: end control, helper, network change, path check, sign-in worker, timer
  Renewing --> Connected: KAIST check
  Waiting --> Off: helper
  Waiting --> Disconnecting: end control, helper
  Waiting --> Connecting: Connect, Retry Now, helper, network change, path check, wake
  Waiting --> Renewing: Retry Now, helper, network change, path check, wake
  Waiting --> ActionRequired: Connect, end control, helper, path check, wake
  ActionRequired --> Off: helper
  ActionRequired --> Disconnecting: Retry Now, end control, helper
  ActionRequired --> Connecting: Allow Keychain Access…, Connect, Enter Verification Code…, Replace Other Session, Request New Code, Retry Now, Save in Account, Sign In Again, helper, network change, path check, sign-in worker
  ActionRequired --> Renewing: Allow Keychain Access…, Connect, Enter Verification Code…, Replace Other Session, Request New Code, Retry Now, Save in Account, Sign In Again, helper, network change, path check, sign-in worker
  ActionRequired --> Waiting: helper, network change, path check, sleep
  Connected --> Disconnecting: end control
  Connected --> Connecting: KAIST check, helper, network change
  Connected --> Renewing: Allow Keychain Access…, KAIST check, Renew Session…, Save in Account, helper, network change
  Connected --> Waiting: helper, network change, sleep
  Connected --> ActionRequired: end control, helper
  note right of Off: no end control
  note right of Disconnecting: no end control
  note right of Connecting: end control: Disconnect, Cancel Sign-in, Stop Trying
  note right of Renewing: end control: Disconnect, Cancel Sign-in, Stop Trying
  note right of Waiting: end control: Disconnect, Stop Trying
  note right of ActionRequired: end control: Disconnect, Cancel Sign-in, Keep Other Session, Stop Trying
  note right of Connected: end control: Disconnect
```

<!-- End of the generated diagram. -->
