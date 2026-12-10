# 3. Context and Scope

Auto KVPN sits between one person's Mac and KAIST's VPN. It owns the connection and nothing beyond it: it does
not manage SSH sessions, other VPN clients or the Mac's saved network settings.

## Business Context

```mermaid
flowchart LR
  Person([The person]) -->|Connect, Disconnect, typed code| AK[Auto KVPN]
  AK -->|state, notifications| Person
  Agents([Scripts and agents]) -->|auto-kvpn command| AK
  AK -->|sign-in, code, session| KAIST[KAIST sign-in and VPN gateway]
  KAIST -->|SMS with the code| Phone([iPhone])
  Phone -->|Text Message Forwarding| Messages[(Messages on this Mac)]
  Messages -->|read only| AK
  AK -->|routes, DNS, launchd, Keychain| macOS[macOS]
```

| Neighbor | Gives Auto KVPN | Gets from Auto KVPN |
| --- | --- | --- |
| The person | The account once, Connect and Disconnect, a typed code or consent when asked | The state, who must act, and the one fix |
| Scripts and agents | `connect`, `disconnect`, `status`, `activity` | Replies and a versioned JSON report |
| KAIST's sign-in pages | A session cookie after the password and SMS code | One sign-in per session, and a logout only when the session is ended on purpose |
| KAIST's VPN gateway | The tunnel, its addresses, routes and DNS | Traffic for KAIST, or for everything when the gateway asks for full routing |
| The iPhone and Messages | The KVPN text with the code | Nothing. Messages is only read. |
| macOS | Network changes, sleep and wake, the login Keychain, launchd | Routes and DNS for the tunnel only, removed when it ends |

## Technical Context

| Channel | Protocol | Owner in Auto KVPN |
| --- | --- | --- |
| KAIST sign-in | HTTPS to KAIST's web sign-in | The sign-in worker, [Sign-in](06-runtime-view.md#sign-in) |
| VPN tunnel | OpenConnect's `nc` protocol to `kvpn.kaist.ac.kr` | The root helper and OpenConnect, [The root helper](05-building-block-view.md#white-box-the-root-helper) |
| The KVPN text | Read-only SQLite reads of the Messages database | `kvpn_sms.py`, run by the sign-in worker |
| The person's commands | A Unix socket in the user's Application Support folder | The command and the app, [Important Interfaces](05-building-block-view.md#important-interfaces) |
| The path and KAIST checks | TCP and DNS probes bound to the physical interface, and DNS through the tunnel | The app, [Recovery and renewal](06-runtime-view.md#recovery-and-renewal) |
