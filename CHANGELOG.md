# Changelog

## 0.2.2 — 2026-12-03 (installation candidate)

- Builds are signed with a local certificate created once by the installer, so Full Disk Access and Keychain trust survive updates.
- The menu names the exact reason the SMS code cannot be read and offers the matching button: Open Full Disk Access Settings, Open Messages or Account Settings. `auto-kvpn status --json` reports the same `action`.
- If you turn on Full Disk Access or Text Message Forwarding while a code is pending, the code is read without a new request. Retry Now during a code wait requests a fresh code.
- A code wait that times out keeps that reason. Unexpected sign-in failures name the failure type instead of blaming the account.
- Saving the password replaces a Keychain item that an earlier build created and this build may not change.
- Added macOS notifications for situations that need you and for a connection down five minutes while online.
- Added About Auto KVPN with version and commit, and an app icon. The installer always builds the checked-out version.

## 0.2.1 — 2026-12-03 (installation candidate)

- Fixed a connection that reported Connected but carried no traffic. The transport sandbox blocked the shell that `/bin/sh` hands off to on macOS, so the network hook never configured the tunnel address, routes or DNS.
- Connected is now reported only after the tunnel is configured. A failed network hook is shown as action needed.
- The packaged-runtime checks now start the real network hook inside the sandbox.
- Reinstalling no longer fails with "Bootstrap failed: 5" while the previous helper is still closing.
- Installing or removing now also closes an app copy started by `auto-kvpn disconnect`, which previously kept the old version running.
- `auto-kvpn --version` reports the installed version when started through the `~/.local/bin` link.

## 0.2.0 — 2026-12-03 (installation candidate)

- Renamed the project and command to `auto-kvpn`. The Mac app is Auto KVPN.
- Replaced the terminal supervisor with a native menu bar controller and an installed restricted helper.
- Made every connection request persistent with automatic renewal until explicit Disconnect.
- Added state icons, account and verification dialogs, renewal timing, VPN address and bounded recent events.
- Added wake/network recovery, capped retry delays and a separate fresh-sign-in limit.
- Replaced persistent service-DNS edits with temporary VPN DNS and connection-owned route cleanup.
- Kept KAIST passwords in Keychain and secrets out of command arguments and returned status.
- Added local build, installation and removal scripts, native network tests and setup/security documentation.
- Retired `kvpn auto`, single-session connections and terminal-based credential entry.

Live gateway, renewal, sleep and dock-change qualification remains pending for this candidate.

## 0.1.0 — 2026-11-28

Initial terminal-based KAIST VPN client, derived from choidjkaist/kvpn and predict-woo/kaist-openconnect. Added saved Keychain credentials, SMS reading, OpenConnect process ownership, automatic renewal and tests.
