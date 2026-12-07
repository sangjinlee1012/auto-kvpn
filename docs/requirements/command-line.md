# Command line and agents requirements

Requirements for the `auto-kvpn` command used by agents and scripts.

[Requirements index](index.md)

| Number | Requirement | Checked by |
| --- | --- | --- |
| CLI-1 | **Agents use fixed operations.** Programs running as the Mac user can `connect`, `disconnect`, read `status [--json]` and `activity` through the same controller as the menu, with no approval prompt. The command takes no password, code or replacement consent. Why: the owner wants agents to turn the VPN on without approving each time, and nothing else. Example: `auto-kvpn connect` starts the app if needed and keeps the connection requested. | Review: the command client offers only these operations. Not checked yet: a test of each operation against the app socket, and of a refused unknown operation. |
| CLI-2 | **Status for scripts.** `auto-kvpn status --json` gives the state, the path, the tunnel with its expiry, and the counts, with named fields and base units. A successful `connect` means the request was accepted, not that the tunnel is up. Why: agents must poll an exact state. The `connection` values are the six states of [STA-1](status.md): `off`, `connecting`, `renewing`, `waiting`, `needs-you` (Action required) and `connected`. Example: `"connection": "connected"`, `"renews_at": "2026-12-07T15:22:05Z"`. | [ControllerTests](../../tests/ControllerTests.swift) covers the tunnel, its renewal time and the diagnostics. Not checked yet: `renewing` is not built, and no test covers the full field set. |
