# auto-kvpn

A small macOS menu bar app that keeps a KAIST KVPN connection requested until you explicitly disconnect. It uses OpenConnect for the tunnel and the KAIST sign-in portal for authentication.

**Version 0.3.0 is a pre-release.** Version 1.0.0 follows after a live test of moving between networks and one observed ten-hour renewal. Until then, do not assume an uninterrupted connection while moving.

## What it does

- **Stays connected until you disconnect.** Connect always means automatic renewal. Auto KVPN renews when KAIST ends the session (ten hours), resumes the session after sleep and network changes, and signs in again only when it must.
- **Reads the SMS code for you.** With iPhone Text Message Forwarding and Full Disk Access, the code is read from Messages as it arrives. You type a code only when macOS or Messages does not allow reading it, and the app says which.
- **Says where the way to KAIST breaks.** Before it signs in, it checks each link: the network, the internet, the KVPN server, the sign-in, the tunnel and KAIST itself. Wi-Fi without internet, a network sign-in page, a dock that lost its DNS settings or a blocked KVPN server are each named in one sentence with the button that fixes it. It never asks for an SMS code while the internet is down.
- **Leaves the rest of your internet alone.** KAIST's KVPN is a split tunnel: only KAIST addresses use it. Auto KVPN also sends only KAIST names (`kaist.ac.kr`) to KAIST's DNS. Every other lookup and every other connection goes directly, as without KVPN. The DNS saved for Wi-Fi or Ethernet is never changed.
- **Shows how the connection performs.** The menu shows the delay to KAIST through the tunnel and to the internet directly over the last hour, the traffic through the tunnel, and today's interruptions.
- **Interrupts you only when you must act.** A notification comes when the app needs you, or when the connection has been down for five minutes while the Mac is online. Time without any network never counts. Recoveries it finishes alone stay silent.
- **Keeps running.** launchd starts the app at login and starts it again after any exit you did not choose, including the "Quit & Reopen" of System Settings. Only **Quit and Disconnect** ends it until the next login.
- **Keeps secrets out of reach.** The KAIST password is in your login Keychain. The app never stores or receives your Mac password. Agents and scripts can connect and disconnect, but nothing they can call returns a password, cookie or code.

The project is independent of KAIST and is not the official KVPN client.

## Requirements

- A working KAIST VPN account and a locally built app for this Mac. Current development and offline testing use Apple silicon and macOS 27. Other macOS versions and Intel Macs are not yet qualified.
- Apple's Command Line Tools with Swift 6 and Homebrew's `python3` and `openconnect`.
- For automatic SMS: Messages on the Mac, iPhone SMS forwarding, a recent KVPN code message and Full Disk Access for Auto KVPN.
- Administrator authorization during installation. Routine Connect and Disconnect do not use `sudo`.

No paid Apple Developer Program membership is required. The installer creates a local code-signing certificate named **Auto KVPN Local Signing** in your login Keychain once, and every build is signed with it. macOS remembers Full Disk Access and Keychain trust by that identity, so updates keep them. If the certificate is deleted, the next install creates a new one and both permissions must be granted again. The app is not notarized for general distribution.

## Build and install

Install prerequisites if needed:

```sh
xcode-select --install
brew install python openconnect
```

Clone, test and install as your normal user:

```sh
git clone https://github.com/sangjinlee1012/auto-kvpn.git
cd auto-kvpn
./scripts/test.sh
./scripts/install.sh
```

The installer creates the signing certificate if it is missing, builds the app and installs it. To update, pull and run the installer again. A requested connection stays requested and comes back by itself after the update, usually without a new SMS code. The first build may show a macOS dialog asking whether `codesign` may use the key **Auto KVPN Local Signing**. Choose **Always Allow** and enter your Mac login password in that macOS dialog. The installer then asks `sudo` for administrator authorization directly. Do not put that password in a configuration file, shell command, chat or the app's account form. Quit the old terminal reconnect tool and any other OpenConnect before installing. The installer refuses to run beside another OpenConnect. Use only one VPN client at a time.

The installer creates:

| Location | Purpose |
| --- | --- |
| `/Applications/AutoKVPN.app` | Menu app, command client, authentication worker and help |
| `/Library/PrivilegedHelperTools/local.auto-kvpn` | Root-owned helper and private copy of OpenConnect with its libraries |
| `/Library/LaunchDaemons/local.auto-kvpn.helper.plist` | Starts and supervises the system helper |
| `~/Library/LaunchAgents/local.auto-kvpn.app.plist` | Starts the menu app after login and again after any exit other than Quit |
| `~/.local/bin/auto-kvpn` | Command-line link |

Add `~/.local/bin` to your shell's `PATH` if it is not already there. Homebrew updates do not change the installed root runtime. Rebuild and reinstall to update that copy and its snapshot of macOS root certificates. The transport requires the macOS `sandbox-exec` command. Apple has deprecated that command, so a future macOS release may require a different transport isolation design.

## First connection

After installation, the shield appears in the menu bar and the **Settings** window opens with the **Setup** checklist. Each row says what is missing and has the button that fixes it:

1. **System helper:** installed by the installer. If it stops answering, **Repair Installation…** restarts it after a macOS administrator dialog.
2. **KAIST account:** save your KAIST ID, password and realm in the **Account** tab. This is never your Mac password. Earlier terminal-tool credentials are not imported.
3. **Automatic SMS codes:** turn on Text Message Forwarding for this Mac on your iPhone (Settings → Apps → Messages), and turn on **Auto KVPN** in **System Settings → Privacy & Security → Full Disk Access**. When System Settings offers **Quit & Reopen**, choose it: the app comes back by itself. If no KVPN code text has arrived in the last 30 days, you type the first code once, and later codes are read automatically.
4. **Notifications:** allow them, so the app can tell you when it needs you.

Then choose **Connect** in the menu. The shield fills when the tunnel is up, and the menu shows the VPN address and when the session renews. **About Auto KVPN** shows the installed version and commit, and **Auto KVPN Help** opens the offline help.

**Disconnect** stops the connection and its renewal until you choose Connect again. Closing the menu has no effect. **Quit and Disconnect** disconnects and quits until the next login.

## The menu

The shield in the menu bar shows the state:

| Shield | State | Meaning |
| --- | --- | --- |
| Filled, with a lock | Connected | KAIST traffic goes through the tunnel. |
| Half filled | Connecting | Signing in, waiting for the SMS code, or starting the tunnel. |
| Crossed out | Waiting | Something outside the Mac is missing, such as the internet. The app retries by itself. |
| With an exclamation mark | Needs you | The menu says what to do and offers the button that does it. |
| Outline | Off | No connection is requested. |

Below the state, the menu shows either the connection's measurements or the sentence that names the problem with the links that work and the first one that does not, for example **Network › Internet**. The first button below is the fix, such as **Open Network Sign-in Page**, **Open Network Settings…**, **Open Full Disk Access Settings…** or **Enter Verification Code…**. **Retry Now** tries again at once. **Settings → Activity** lists the recent state changes.

## Daily use and automation

```sh
auto-kvpn connect
auto-kvpn status
auto-kvpn status --json
auto-kvpn activity
auto-kvpn disconnect
```

`connect` and `disconnect` are idempotent and start the installed app if necessary. A successful command means the request was accepted. `status` prints the one sentence the menu shows. `status --json` gives scripts and agents the whole state:

| Field | Meaning |
| --- | --- |
| `requested` | Whether a connection is requested. |
| `connection` | `off`, `connecting`, `waiting`, `needs-you` or `connected`. |
| `message` | The sentence the menu shows. |
| `fix` | The fix the menu offers, such as `full-disk-access` or `network-settings`, or null. |
| `path` | Each link (`network`, `internet`, `server`, `sign-in`, `tunnel`, `kaist`) as `ok`, `broken` or `unknown`. |
| `tunnel` | When connected: `interface`, `address`, `routes` (`split` or `full`), `connected_at` and `renews_at`. |
| `statistics` | Today's `interruptions_today` and `longest_gap_today_seconds`, the latest `kaist_delay_ms` and `internet_delay_ms`, and the tunnel's `received_bytes` and `sent_bytes`. |

No password, cookie or verification code is ever returned. Agents running as your Mac user can use these commands without an administrator prompt. This grants no access to remote machines. Any separate authorization for a host still applies.

## Sleep, moving and limitations

Auto KVPN does not keep the Mac awake and does not renew while it sleeps. On wake or a change of network, it checks the path and resumes the existing session when KAIST still accepts it, without a new SMS code. If the session has ended, it signs in again. Retries wait 2, 5, 10, 20 and then 30 seconds, and a change of network starts them again at once. Without any network, the app waits for macOS to report one. Fresh sign-ins are limited to three per hour, also across restarts. A wrong password, a conflicting session or an unexpected sign-in page stop automatic sign-in until you act, instead of sending more SMS codes.

While connected, it measures once a minute: one DNS question to KAIST's DNS server through the tunnel, and one small request to Apple's internet check over the physical network. If KAIST stops answering twice in a row although it answered earlier on the same tunnel, Auto KVPN rebuilds the tunnel. The app checks the helper every ten seconds. It does not sample traffic beyond reading the tunnel's byte counters when the menu opens.

Limits:

- Open SSH sessions, transfers or downloads can break when the Mac moves to another network or sleeps. The tunnel comes back, but the applications must reconnect.
- Noticing a broken network can take up to a minute.
- A connected shield means the tunnel is up and KAIST's DNS answers. It does not prove that every KAIST host or service is reachable.
- A network sign-in page (captive portal) needs you in the browser. The app detects it and opens it.
- Only IPv4 is supported. IPv6 tunnel addresses and excluded routes are refused. OpenConnect's `nc` protocol for this gateway is marked experimental. There is no kill switch: if the tunnel is down, KAIST addresses are simply unreachable.
- The app starts after login, not before. A change to KAIST's sign-in pages can break sign-in until Auto KVPN is updated. A new sign-in does not silently replace a session that is active on another device.
- Automatic SMS depends on iPhone forwarding, Full Disk Access and recognizing KAIST's sender.

## Troubleshooting and removal

- **Needs you:** read the sentence in the menu and use the button below it. Then choose **Retry Now**.
- **Waiting:** the menu names the missing link. Wi-Fi without internet or a network sign-in page needs you in the browser. A blocked KVPN server is retried by itself.
- **The office Ethernet has no DNS after plugging in the dock:** on another port of the Mac, the dock's Ethernet appears to macOS as a new network service without your saved settings. The menu names the service that has them and their DNS servers, such as Thunderbolt Ethernet Slot 0 with 143.248.1.177 and 143.248.2.177. Move the dock back to that port, or enter those DNS servers for the new service in Network Settings. Auto KVPN never writes saved DNS settings itself.
- **The system helper does not answer:** choose **Repair Installation…** in the menu or in Settings, or run `./scripts/install.sh` again.
- **Codes are not read automatically:** Settings → Setup names the cause: Full Disk Access is off, Messages has no texts (Text Message Forwarding is off), or no KVPN code text arrived in the last 30 days. Type the code meanwhile with **Enter Verification Code…**.
- **The saved password cannot be used after an update:** save it again in Settings → Account. The app replaces the old Keychain item.

To remove the app, its helper and its login item, choose **Remove Auto KVPN…** in Settings → Setup, or run:

```sh
./scripts/uninstall.sh
```

Removal keeps `~/Library/Application Support/auto-kvpn/preferences.json` and the Keychain item named **Auto KVPN KAIST password** with service `local.auto-kvpn`. Remove those separately if you also want to forget the account. Legacy terminal-tool files and its `kvpn` Keychain entry are separate and are not deleted.

See [architecture and security](docs/architecture.md) for ownership and [development](docs/development.md) for tests and release checks. The app includes offline [usage help](docs/usage.html).

## License and acknowledgments

The project is MIT licensed. Its authentication flow derives from [choidjkaist/kvpn](https://github.com/choidjkaist/kvpn) and [predict-woo/kaist-openconnect](https://github.com/predict-woo/kaist-openconnect). Attribution is preserved in [LICENSE](LICENSE).

OpenConnect and its dependencies have their own licenses. The build copies your locally installed runtime for local use. This repository does not distribute those binaries. See [OpenConnect](https://www.infradead.org/openconnect/) and your Homebrew packages for source and licensing before redistributing a bundled app.
