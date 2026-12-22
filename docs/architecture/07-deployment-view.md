# 7. Deployment View

Auto KVPN runs on one Mac, the one that built it. A second environment, a GitHub-hosted macOS runner, only runs
the offline checks.

## Infrastructure Level 1

**Motivation.** There is no download: `scripts/install.sh` builds on the Mac that runs it, signs with a local
identity and installs ([Build locally, ship no binary](decisions/0003-build-locally-ship-no-binary.md)). The privileged
parts live in root-owned folders, so that the user's own programs cannot replace what root runs.

**Quality and/or performance features.** launchd keeps the helper alive and restarts the app after any exit
except **Quit**, so a crash does not end connection management. OpenConnect and its libraries are copied into the
helper's folder, so a Homebrew upgrade cannot change the running transport.

**Mapping of building blocks to infrastructure:**

| Building block | Installed at | Started by |
| --- | --- | --- |
| Menu app `AutoKVPN` | `/Applications/AutoKVPN.app` | The LaunchAgent `~/Library/LaunchAgents/local.auto-kvpn.app.plist`, at login |
| Command `auto-kvpn` | Inside the app, linked from `~/.local/bin/auto-kvpn` | The person or a script |
| Sign-in worker | Inside the app, run with the Python the build recorded | The menu app, once per sign-in |
| Root helper `AutoKVPNHelper` | `/Library/PrivilegedHelperTools/local.auto-kvpn` | The LaunchDaemon `/Library/LaunchDaemons/local.auto-kvpn.helper.plist` |
| OpenConnect | The helper's folder, with its libraries and a snapshot of the system roots | The helper, under the sandbox profile |
| Offline checks | A GitHub-hosted macOS runner | The [Checks workflow](../../.github/workflows/checks.yml) |

The [installation guide](../user/installation.md#installed-files-and-retained-data) lists every installed file for
users.

## Infrastructure Level 2

### The Mac

What each building block keeps on the Mac, and where.

| Location | Owner | Holds |
| --- | --- | --- |
| `~/Library/Application Support/auto-kvpn/preferences.json` | App | Account name, realm, the saved Connect choice, the **Verification code** setting and its format version, 2.2. Formats 1, 2.0 and 2.1 are read. Another major version is refused by name, and unknown or damaged files are kept and reported, never overwritten. |
| `~/Library/Application Support/auto-kvpn/activity.sqlite3` | App | Saved Activity: problems and renewals with their stages, outcomes and KAIST's redacted reply to the code request, for 30 days or 1,000 entries, unresolved entries kept first. One writer on a background queue. A storage error leaves the connection working. |
| `~/Library/Preferences/local.auto-kvpn.app.plist` | App | Where the app is shown, the icon's colors and connection symbol, the statistics refresh interval and the status window's frame |
| Login Keychain | App | The KAIST password |
| `/var/run/auto-kvpn-helper/routes.json` | Helper | The route journal. Under `/var/run`, so a restart of the Mac clears it with the routes. |
| `/var/run/auto-kvpn-helper/session.json` | Helper | The session during an upgrade only |
| `/Library/Logs/auto-kvpn/transport.log` | Helper | The redacted transport log, at most two files of 1 MiB |

Live history, probe samples and recent diagnostic messages are held in memory with fixed caps and reset with the app. History's ticks come from each transition ([`HistoryMarks.swift`](../../macos/App/HistoryMarks.swift)).
