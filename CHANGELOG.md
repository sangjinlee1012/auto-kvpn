# Changelog

## 0.3.1 — 2026-12-04 (installation candidate)

- Added explicit Replace Other Session for one fresh attempt. Automatic recovery never infers ownership from a saved expiry, and replacement honors the three-per-hour sign-in limit.
- Fixed stale authentication/probe replies after Stop, account changes, sleep and network moves. Account changes discard a previous account's stopped session. An offline heartbeat cannot restore a Connected indication.
- Connected now waits for a successful KAIST DNS response through the actual tunnel. The probe tries supplied resolvers within one time budget. Two failures rebuild even a tunnel that never answered.
- Quit waits for confirmed helper shutdown. Transport termination has an eight-second grace period, and repeated stops do not extend it.
- Setup reports failed helper reads and SMS checks accurately, coalesces repeated checks, explains permissions and treats notifications as optional. Long guidance scrolls without hiding the bottom actions.
- Upgrades stage the payload, verify new-helper readiness and restore previous files on failure. Failed recovery retains its staging directory. Removal refuses to discard an incomplete route journal.
- Added helper protocol compatibility checks, settings format protection and app/helper/OpenConnect identities in status.
- The app's removal action runs the protected installed script and reports administrator-operation failures.
- Failed Keychain updates preserve the existing password. Access errors explain unlocking and permissions before suggesting account recovery. Added duplicate-Connect and duplicate-transport coverage.
- Split the user manual into installation and usage guides. Offline help is generated from the same Markdown. Added repository checks and release/maintenance guidance.

Offline tests and packaged-runtime checks support installation testing. Current-build sleep/movement, real ten-hour renewal and privileged installation/removal qualification remain separate live checks.

## 0.3.0 — 2026-12-04 (pre-release)

- Before signing in, the app checks each link of the way to KAIST: the network, the internet, the KVPN server, the sign-in, the tunnel and KAIST. A broken link is named in one sentence with the button that fixes it, such as Open Network Sign-in Page for a captive network or Open Network Settings… for a network without DNS. No SMS code is requested while the internet or the KVPN server cannot be reached.
- A dock moved to another Mac port is recognized: the menu names the network service that holds the saved settings and its DNS servers.
- Only KAIST names (`kaist.ac.kr`, its reverse addresses and the domains the gateway names) go to KAIST's DNS in a split tunnel. Other lookups use the network's own DNS again, which was the cause of slower browsing in 0.2.
- Five states: Off, Connecting, Waiting, Needs you and Connected. Waiting for an automatically read SMS code is Connecting, not Needs you.
- The menu shows a status card: the VPN address, the renewal time, the delay to KAIST through the tunnel and to the internet directly over the last hour, the tunnel's traffic and today's interruptions.
- While connected, KAIST's DNS is asked once a minute. If it stops answering after it answered on the same tunnel, the tunnel is rebuilt.
- A Settings window with Setup, Account and Activity. Setup checks the system helper, the account, automatic SMS codes and notifications, and offers the fix for each. It opens by itself on first use. Repair Installation… restarts the helper and Remove Auto KVPN… removes the app.
- launchd owns the app: any exit the person did not choose, including System Settings' Quit & Reopen, starts it again. A copy opened from Finder hands over to launchd.
- Installing over a running connection is an upgrade: the connection stays requested and comes back by itself. The installer refuses only a foreign OpenConnect.
- Notifications wait for each cause's own delay, and time without any network never counts toward an outage.
- `auto-kvpn status --json` reports `connection`, `fix`, `path`, `tunnel` and `statistics`. `auto-kvpn activity` replaces `auto-kvpn logs`.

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
