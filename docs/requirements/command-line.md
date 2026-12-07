# Command line and agents requirements

Requirements for the `auto-kvpn` command used by agents and scripts.

[Requirements index](index.md)

| Number | Requirement | Implemented by | Checked by |
| --- | --- | --- | --- |
| CLI-1 | **Agents use fixed operations.** Programs running as the Mac user can `connect`, `disconnect`, read `status [--json]` and `activity` through the same controller as the menu, with no approval prompt. The command takes no password, code or replacement consent. Why: the owner wants agents to turn the VPN on without approving each time, and nothing else. Example: `auto-kvpn connect` starts the app if needed and keeps the connection requested. | `macos/Client/Client.swift`, `macos/App/Controller.swift` | Review: no test runs the command client against the app socket. Needs: a test of each operation and of a refused unknown operation. |
| CLI-2 | **Status for scripts.** `auto-kvpn status --json` gives the state, the path, the tunnel with its expiry, and the counts, with named fields and base units. A successful `connect` means the request was accepted, not that the tunnel is up. Why: agents must poll an exact state. The `connection` values are the six states of [STA-1](status.md): `off`, `connecting`, `renewing`, `waiting`, `needs-you` (Action required) and `connected`. `renewing` is new in 0.4.0, and the other five are unchanged. Example: `"connection": "connected"`, `"renews_at": "2026-12-07T15:22:05Z"`. | `macos/App/Controller.swift` (status), `macos/App/Statistics.swift` | Partly: `connectedTunnelReportsEveryLinkAndItsRenewal` in `tests/ControllerTests.swift`, `recentDiagnosticsAlwaysFitTheCommandProtocolAndKeepTheLatestMessage` in `tests/ControllerTests.swift`. Needs: a test of the full field set. |
