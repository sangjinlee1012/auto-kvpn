# Command line and agents requirements

Requirements for the `auto-kvpn` command used by scripts and AI coding agents.

[Requirements index](index.md)

| Number | Requirement | Checked by |
| --- | --- | --- |
| CLI-1 | **Agents use fixed operations.** Programs running as the Mac user can `connect`, `disconnect`, read `status [--json]` and `activity` through the same controller as the menu, with no approval prompt. The command takes no password, code or replacement consent. Why: scripts and coding agents must turn the VPN on without an approval each time, and must be able to do nothing else. Example: `auto-kvpn connect` starts the app if needed and keeps the connection requested. | [ControllerTests](../../tests/ControllerTests.swift) checks that the app accepts the four operations and refuses any other request. Review: the command client sends only these operations. Not checked yet: the command over the real app socket, which only the installed app has. |
| CLI-2 | **Status for scripts.** `auto-kvpn status --json` gives the state, the path, the tunnel with its expiry, and the counts, with named fields and base units. A successful `connect` means the request was accepted, not that the tunnel is up. The report carries `"format": "1.0"`, and a reader refuses another major format. A code or consent deadline is in `deadline`. Why: agents must poll an exact state and tell a renewal from a failure. The `connection` values are the six states of [STA-1](status.md): `off`, `connecting`, `renewing`, `waiting`, `needs-you` (Action required) and `connected`. Example: `"connection": "connected"`, `"renews_at": "2026-12-07T15:22:05Z"`. | [ControllerTests](../../tests/ControllerTests.swift) decodes the real output as the declared report, pins its field set, and checks the tunnel, its renewal time, `renewing` and the diagnostics. |
