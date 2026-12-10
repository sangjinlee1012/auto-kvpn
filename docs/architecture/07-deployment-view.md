# 7. Deployment View

Auto KVPN is built on the Mac that runs it, by `scripts/install.sh`, and installed in three places: the app in `/Applications/AutoKVPN.app`, the root helper with its own OpenConnect in `/Library/PrivilegedHelperTools/local.auto-kvpn`, and two launchd jobs, a LaunchDaemon that keeps the helper alive and a LaunchAgent that starts the app at login. The [installation guide](../user/installation.md#installed-files-and-retained-data) lists every installed file for users. The CI workflow builds nothing it installs: it runs the offline checks on a GitHub macOS runner.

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

Live history, probe samples and recent diagnostic messages are held in memory with fixed caps and reset with the app. History's ticks come from each transition ([`HistoryMarks.swift`](../../macos/App/HistoryMarks.swift)).
